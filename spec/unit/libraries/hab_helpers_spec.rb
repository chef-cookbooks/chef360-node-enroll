# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

describe HabHelpers do
  describe '.parse_major' do
    {
      'hab 1.6.1243/20250101' => 1,
      'hab 2.0.12/20260101' => 2,
      'hab v2.1.0' => 2,
      "hab 1.6.0\n" => 1,
    }.each do |out, major|
      it "parses #{out.inspect} as #{major}" do
        expect(described_class.parse_major(out)).to eq(major)
      end
    end

    it 'returns nil for garbage or nil' do
      expect(described_class.parse_major('nothing')).to be_nil
      expect(described_class.parse_major(nil)).to be_nil
    end
  end

  describe '.origin / .channel / .pkg_ident' do
    %w(hab hab-sup hab-launcher windows-service).each do |pkg|
      it "puts #{pkg} in core/stable on 1.x and chef/base on 2.x" do
        expect(described_class.origin(pkg, 1)).to eq('core')
        expect(described_class.channel(pkg, 1)).to eq('stable')
        expect(described_class.origin(pkg, 2)).to eq('chef')
        expect(described_class.channel(pkg, 2)).to eq('base')
      end
    end

    it 'keeps cacerts in core on both versions, channel following the major' do
      expect(described_class.origin('cacerts', 1)).to eq('core')
      expect(described_class.origin('cacerts', 2)).to eq('core')
      expect(described_class.pkg_ident('cacerts', 2)).to eq('core/cacerts')
      expect(described_class.channel('cacerts', 1)).to eq('stable')
      expect(described_class.channel('cacerts', 2)).to eq('base')
    end

    it 'strips an existing origin and treats an unknown major as 1.x' do
      expect(described_class.pkg_ident('core/hab-sup', 2)).to eq('chef/hab-sup')
      expect(described_class.pkg_ident('hab-sup', nil)).to eq('core/hab-sup')
      expect(described_class.channel('hab', nil)).to eq('stable')
    end
  end

  describe '.supervisor_action / .upgrade_supported?' do
    it 'upgrades only on 2.x when requested' do
      expect(described_class.supervisor_action(2, true)).to eq(:upgrade)
      expect(described_class.supervisor_action(2, false)).to eq(:install)
      expect(described_class.supervisor_action(1, true)).to eq(:install)
      expect(described_class.supervisor_action(nil, true)).to eq(:install)
    end

    it 'reports upgrade support' do
      expect(described_class.upgrade_supported?(2)).to be true
      expect(described_class.upgrade_supported?(1)).to be false
    end
  end

  describe '.pkg_installed?' do
    it 'finds a package version dir under the root' do
      Dir.mktmpdir do |root|
        expect(described_class.pkg_installed?('core', 'cacerts', root)).to be false
        FileUtils.mkdir_p(File.join(root, 'pkgs', 'core', 'cacerts', '2024', '20240101'))
        expect(described_class.pkg_installed?('core', 'cacerts', root)).to be true
        expect(described_class.pkg_installed?('chef', 'hab-sup', root)).to be false
      end
    end
  end

  describe '.prepare_env' do
    it 'sets hab env and adds the hab dir to PATH once' do
      allow(described_class).to receive(:hab_bin).and_return('/opt/x/hab')
      env = { 'PATH' => '/usr/bin' }
      described_class.prepare_env('https://bldr.example.com', env)
      described_class.prepare_env('https://bldr.example.com', env)
      expect(env['HAB_LICENSE']).to eq('accept')
      expect(env['HAB_BLDR_URL']).to eq('https://bldr.example.com')
      expect(env['PATH']).to eq("/usr/bin#{File::PATH_SEPARATOR}/opt/x")
    end
  end

  describe '.public_builder?' do
    it 'is true for the public builder and nil/empty defaults' do
      ['https://bldr.habitat.sh', 'https://bldr.habitat.sh/', 'HTTPS://BLDR.HABITAT.SH', 'https://bldr.habitat.sh:443/', 'bldr.habitat.sh', 'http://bldr.habitat.sh', nil, '', '  '].each do |url|
        expect(described_class.public_builder?(url)).to be(true), url.inspect
      end
    end

    it 'is false for on-prem and look-alike URLs' do
      ['https://bldr.example.com', 'https://builder.local:9636', 'https://bldr.habitat.sh.evil.com', 'https://evil.com/bldr.habitat.sh', 'https://bldr.habitat.sh:9636', 'https://[bad'].each do |url|
        expect(described_class.public_builder?(url)).to be(false), url
      end
    end
  end

  describe '.with_env' do
    before { allow(described_class).to receive(:hab_bin).and_return('/opt/x/hab') }

    it 'sets the hab env and token inside the block and restores previous values after' do
      env = { 'PATH' => '/usr/bin', 'HAB_LICENSE' => 'old', 'HAB_AUTH_TOKEN' => 'prev' }
      inside = nil
      described_class.with_env('https://bldr.habitat.sh', 'tok', env) { inside = env.dup }
      expect(inside).to include('HAB_LICENSE' => 'accept', 'HAB_AUTH_TOKEN' => 'tok', 'HAB_BLDR_URL' => 'https://bldr.habitat.sh')
      expect(inside['PATH']).to end_with('/opt/x')
      expect(env).to eq('PATH' => '/usr/bin', 'HAB_LICENSE' => 'old', 'HAB_AUTH_TOKEN' => 'prev')
    end

    it 'sets the token for the public builder (default, explicit, case/port/slash variants)' do
      ['https://bldr.habitat.sh', nil, '', 'HTTPS://Bldr.Habitat.sh/', 'https://bldr.habitat.sh:443'].each do |url|
        env = { 'PATH' => '/usr/bin' }
        expect(described_class.with_env(url, 'tok', env) { env['HAB_AUTH_TOKEN'] }).to eq('tok'), url.inspect
      end
    end

    it 'does not set the token for an on-prem or other builder' do
      %w(https://bldr.example.com http://bldr.habitat.sh:9636 https://bldr.habitat.sh.evil.com).each do |url|
        env = { 'PATH' => '/usr/bin' }
        expect(described_class.with_env(url, 'tok', env) { env.key?('HAB_AUTH_TOKEN') }).to be(false), url
      end
    end

    it 'removes variables that were unset before and restores on exceptions' do
      env = { 'PATH' => '/usr/bin' }
      expect { described_class.with_env('https://bldr.habitat.sh', 'tok', env) { raise 'x' } }.to raise_error('x')
      expect(env).to eq('PATH' => '/usr/bin')
    end

    it 'returns the block value and leaves the token alone when none is given' do
      env = { 'PATH' => '/usr/bin' }
      expect(described_class.with_env(nil, nil, env) { env.key?('HAB_AUTH_TOKEN') }).to be false
    end
  end

  describe '.unit_hab_bin' do
    it 'prefers /bin/hab, then the detected binary, then /bin/hab' do
      allow(File).to receive(:executable?).and_call_original
      allow(File).to receive(:executable?).with('/bin/hab').and_return(true)
      expect(described_class.unit_hab_bin).to eq('/bin/hab')
      allow(File).to receive(:executable?).with('/bin/hab').and_return(false)
      allow(described_class).to receive(:hab_bin).and_return('/usr/local/bin/hab')
      expect(described_class.unit_hab_bin).to eq('/usr/local/bin/hab')
      allow(described_class).to receive(:hab_bin).and_return(nil)
      expect(described_class.unit_hab_bin).to eq('/bin/hab')
    end
  end

  describe '.installed_major' do
    before { described_class.reset_installed_major! }
    after { described_class.reset_installed_major! }

    it 'memoizes per binary until reset' do
      cmd = instance_double(Mixlib::ShellOut, run_command: nil, error?: false, stdout: "hab 2.0.5/2026\n")
      expect(Mixlib::ShellOut).to receive(:new).once.and_return(cmd)
      2.times { expect(described_class.installed_major('/usr/bin/hab')).to eq(2) }
      described_class.reset_installed_major!
      expect(Mixlib::ShellOut).to receive(:new).once.and_return(cmd)
      described_class.installed_major('/usr/bin/hab')
    end

    it 'is nil without a binary' do
      expect(described_class.installed_major(nil)).to be_nil
    end

    it 'parses the output of hab --version' do
      cmd = instance_double(Mixlib::ShellOut, run_command: nil, error?: false, stdout: "hab 2.0.5/2026\n")
      allow(Mixlib::ShellOut).to receive(:new).and_return(cmd)
      expect(described_class.installed_major('/usr/bin/hab')).to eq(2)
    end

    it 'is nil when the command errors' do
      cmd = instance_double(Mixlib::ShellOut, run_command: nil, error?: true, stdout: '')
      allow(Mixlib::ShellOut).to receive(:new).and_return(cmd)
      expect(described_class.installed_major('/usr/bin/hab')).to be_nil
    end
  end

  describe '.sup_responding?' do
    def stub_cmd(code, out: '', err: '')
      cmd = instance_double(Mixlib::ShellOut, run_command: nil, exitstatus: code, stdout: out, stderr: err)
      allow(Mixlib::ShellOut).to receive(:new).and_return(cmd)
    end

    it 'is false without a binary' do
      expect(described_class.sup_responding?(nil)).to be false
    end

    it 'is true on exit 0 or a "No services loaded" reply' do
      stub_cmd(0)
      expect(described_class.sup_responding?('hab')).to be true
      stub_cmd(1, out: 'No services loaded.')
      expect(described_class.sup_responding?('hab')).to be true
    end

    it 'is false on other failures' do
      stub_cmd(1, err: 'connection refused')
      expect(described_class.sup_responding?('hab')).to be false
    end
  end

  describe '.wait_for_sup' do
    it 'returns true once the supervisor responds' do
      allow(described_class).to receive(:sup_responding?).and_return(false, true)
      expect(described_class.wait_for_sup(timeout: 5, interval: 0.01)).to be true
    end

    it 'raises on timeout' do
      allow(described_class).to receive(:sup_responding?).and_return(false)
      expect { described_class.wait_for_sup(timeout: 0.05, interval: 0.01) }.to raise_error(/Timed out after 0.05s/)
    end
  end

  describe '.wait_for_file' do
    it 'returns true when the file exists' do
      Dir.mktmpdir do |dir|
        f = File.join(dir, 'x')
        File.write(f, '')
        expect(described_class.wait_for_file(f, timeout: 1, interval: 0.01)).to be true
      end
    end

    it 'raises on timeout' do
      expect { described_class.wait_for_file('/nonexistent/spec/file', timeout: 0.05, interval: 0.01) }
        .to raise_error(/Timeout reached/)
    end
  end
end
