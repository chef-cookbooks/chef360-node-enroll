action_class do
  def install_hab_full
    HabHelpers.reset_installed_major!
    download_and_extract_hab_package
    install_and_configure_hab
  end

  def install_node_mgmt_full
    with_hab_env do
      install_node_agent_package

      manage_nodeman_config_file

      load_node_agent_service
    end
  end

  def download_and_extract_hab_package
    # hab is already installed (any version): do not download/replace it
    return if HabHelpers.hab_bin

    hab_package_tgz = 'hab-download-linux.tar.gz'
    work_dir = new_resource.working_dir_path

    directory work_dir do
      recursive true
    end

    remote_file "#{work_dir}/#{hab_package_tgz}" do
      source "#{new_resource.chef_platform_url}:#{new_resource.api_port}/node/enrollment/v1/static/habdownload/#{hab_package_tgz}"
      ssl_verify_mode new_resource.ssl_verify_mode
      action :create
    end

    directory "#{work_dir}/hab_package"

    archive_file 'extract_hab' do
      path "#{work_dir}/#{hab_package_tgz}"
      destination work_dir
      overwrite true
      action :extract
      not_if { ::File.exist?("#{work_dir}/hab-x86_64-linux.tar.gz") }
    end

    archive_file 'extract_hab_bin' do
      path "#{work_dir}/hab-x86_64-linux.tar.gz"
      destination "#{work_dir}/hab_package"
      # No strip_components: that archive_file property is missing on Chef 17.3; the binary is
      # located with hab_extracted_bin instead (tarball nests it in a hab-<version>-... directory)
      overwrite true
      action :extract
      not_if { hab_extracted_bin(work_dir) }
    end
  end

  # Path of the extracted hab binary (nested or flat layout), or nil
  def hab_extracted_bin(work_dir)
    Dir.glob("#{work_dir}/hab_package/{,*/}hab").find { |f| ::File.file?(f) }
  end

  def install_and_configure_hab
    create_hab_cert

    work_dir = new_resource.working_dir_path
    remote_file '/usr/bin/hab' do
      source lazy { "file://#{hab_extracted_bin(work_dir)}" }
      mode '0755'
      action :create_if_missing
      only_if { hab_extracted_bin(work_dir) }
    end

    sup_upgraded = false
    with_hab_env do
      install_hab_runtime_pkg('cacerts')
      sup_upgraded = install_hab_supervisor_pkgs
    end

    # Kept as shell-out: `hab pkg path` is the authoritative resolver for the latest installed cacerts
    ca_cert_pkg_path = shell_out(HabHelpers.hab_bin || 'hab', 'pkg', 'path', 'core/cacerts').stdout
    ssl_cert_file = "#{ca_cert_pkg_path.chomp}/ssl/cert.pem"
    unit_path = '/etc/systemd/system/hab-sup.service'
    unit_existed = ::File.exist?(unit_path)

    execute 'hab-sup-systemd-daemon-reload' do
      command 'systemctl daemon-reload'
      action :nothing
    end

    unit = template unit_path do
      cookbook node['enroll']['cookbook_name']
      source 'hab-sup.service.erb'
      variables(
        ssl_cert_file: lazy { ssl_cert_file },
        hab_builder_url: new_resource.hab_builder_url,
        hab_bin: HabHelpers.unit_hab_bin
      )
      notifies :run, 'execute[hab-sup-systemd-daemon-reload]', :immediately
    end

    declare_wait_for_hab_sup

    # Enable and start are separate resources: Chef fires :immediately notifications after
    # each action of a multi-action resource, which would run the wait before the start.
    service 'hab-sup' do
      action :enable
    end

    service 'start_hab_sup' do
      service_name 'hab-sup'
      action :start
      notifies :run, 'ruby_block[wait_till_hab_sup_is_up]', :immediately
    end

    # Restart a pre-existing Supervisor when its unit changed or it was upgraded
    return unless unit_existed && (sup_upgraded || unit.updated_by_last_action?)

    service 'restart_hab_sup' do
      service_name 'hab-sup'
      action :restart
      notifies :run, 'ruby_block[wait_till_hab_sup_is_up]', :immediately
    end
  end
end
