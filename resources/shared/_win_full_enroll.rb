action_class do
  def install_hab_full
    HabHelpers.reset_installed_major!
    download_and_install_hab_windows
    create_hab_cert
    configure_hab_windows
  end

  # Bootstraps hab.exe from the Chef 360 served zip. Skipped when hab is already installed.
  def download_and_install_hab_windows
    return if HabHelpers.hab_bin

    working_dir_path = new_resource.working_dir_path
    extracted_dir = "#{working_dir_path}\\extracted_hab"
    hab_path = ::File.join(ENV['ProgramData'], 'Habitat')

    directory extracted_dir do
      recursive true
      action :create
    end

    remote_file "#{working_dir_path}\\hab.zip" do
      source "#{new_resource.chef_platform_url}:#{new_resource.api_port}/node/enrollment/v1/static/habdownload/hab-download-windows.zip"
      ssl_verify_mode new_resource.ssl_verify_mode
      action :create
    end

    # The download zip wraps a hab-*.zip; extract it, then extract the inner zip
    archive_file 'extract_hab_download' do
      path "#{working_dir_path}\\hab.zip"
      destination working_dir_path
      overwrite true
      action :extract
      not_if { ::File.exist?("#{working_dir_path}\\extracted.txt") }
    end

    archive_file 'extract_hab_zip' do
      path lazy { ::Dir.glob(::File.join(working_dir_path, 'hab-*.zip')).first }
      destination extracted_dir
      overwrite true
      action :extract
      not_if { ::File.exist?("#{working_dir_path}\\extracted.txt") }
    end

    # If the zip contained a single top-level directory, flatten it into extracted_dir
    ruby_block 'flatten_extracted_hab' do
      block do
        items = ::Dir.children(extracted_dir)
        if items.length == 1 && ::File.directory?(::File.join(extracted_dir, items.first))
          inner = ::File.join(extracted_dir, items.first)
          ::Dir.children(inner).each { |c| ::FileUtils.mv(::File.join(inner, c), extracted_dir, force: true) }
          ::FileUtils.rm_rf(inner)
        end
      end
      not_if { ::File.exist?("#{working_dir_path}\\extracted.txt") }
    end

    file "#{working_dir_path}\\extracted.txt" do
      content ''
      action :create_if_missing
    end

    directory hab_path

    ruby_block 'install_hab' do
      block { ::FileUtils.cp_r(::Dir.glob(::File.join(extracted_dir, '*')), hab_path) }
      not_if { ::File.exist?(::File.join(hab_path, 'hab.exe')) }
    end

    windows_path hab_path do
      action :add
    end
  end

  def configure_hab_windows
    sup_upgraded = false
    with_hab_env do
      install_hab_runtime_pkg('windows-service')
      sup_upgraded = install_hab_supervisor_pkgs
    end

    declare_wait_for_hab_sup

    windows_service 'Habitat' do
      action :start
      notifies :run, 'ruby_block[wait_till_hab_sup_is_up]', :immediately
    end

    return unless sup_upgraded

    windows_service 'restart_habitat' do
      service_name 'Habitat'
      action :restart
      notifies :run, 'ruby_block[wait_till_hab_sup_is_up]', :immediately
    end
  end

  def install_node_mgmt_full
    with_hab_env do
      install_node_agent_package

      manage_nodeman_config_file

      load_node_agent_service
    end
  end
end
