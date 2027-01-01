# frozen_string_literal: true

require 'spec_helper'
require 'openssl'
require 'stringio'

describe HTTPHelper do
  def self_signed(cn)
    key = OpenSSL::PKey::RSA.new(2048)
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = 1
    cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=#{cn}")
    cert.public_key = key.public_key
    cert.not_before = Time.now - 60
    cert.not_after = Time.now + 3600
    cert.sign(key, OpenSSL::Digest.new('SHA256'))
    cert
  end

  let(:uri) { URI.parse('https://chef360.example.com:31000/x') }
  let(:tmpdir) { Dir.mktmpdir('trusted_certs') }
  let(:cert) { self_signed('spec-trusted') }

  around do |ex|
    saved = Chef::Config[:trusted_certs_dir]
    Chef::Config[:trusted_certs_dir] = tmpdir
    ex.run
    Chef::Config[:trusted_certs_dir] = saved
    FileUtils.rm_rf(tmpdir)
  end

  describe 'verify mode' do
    [:verify_peer, 'verify_peer'].each do |mode|
      it "uses VERIFY_PEER for #{mode.inspect}" do
        expect(described_class.send(:build_http, uri, mode).verify_mode).to eq(OpenSSL::SSL::VERIFY_PEER)
      end
    end

    [:verify_none, 'verify_none', nil].each do |mode|
      it "uses VERIFY_NONE for #{mode.inspect}" do
        http = described_class.send(:build_http, uri, mode)
        expect(http.verify_mode).to eq(OpenSSL::SSL::VERIFY_NONE)
        expect(http.cert_store).to be_nil
      end
    end
  end

  describe 'cert store' do
    def trusted?(store, c)
      ctx = OpenSSL::X509::StoreContext.new(store, c, [])
      ctx.verify
    end

    it 'includes certs from Chef::Config[:trusted_certs_dir] (.crt and .pem)' do
      File.write(File.join(tmpdir, 'a.crt'), cert.to_pem)
      other = self_signed('spec-other')
      File.write(File.join(tmpdir, 'b.pem'), other.to_pem)
      store = described_class.send(:build_cert_store)
      expect(trusted?(store, cert)).to be true
      expect(trusted?(store, other)).to be true
      expect(trusted?(store, self_signed('spec-untrusted'))).to be false
    end

    it 'skips a bad file with a warning and still loads good ones' do
      File.write(File.join(tmpdir, 'bad.crt'), 'not a certificate')
      File.write(File.join(tmpdir, 'good.crt'), cert.to_pem)
      expect(Chef::Log).to receive(:warn).with(/bad\.crt/)
      store = nil
      expect { store = described_class.send(:build_cert_store) }.not_to raise_error
      expect(trusted?(store, cert)).to be true
    end

    it 'adds the root_ca property' do
      store = described_class.send(:build_cert_store, cert.to_pem)
      expect(trusted?(store, cert)).to be true
    end

    it 'does not raise for an invalid root_ca' do
      expect(Chef::Log).to receive(:warn).with(/root_ca/)
      expect { described_class.send(:build_cert_store, 'garbage') }.not_to raise_error
    end

    it 'works without a trusted_certs_dir' do
      Chef::Config[:trusted_certs_dir] = nil
      expect { described_class.send(:build_cert_store) }.not_to raise_error
    end
  end

  describe 'logging' do
    it 'never logs response bodies, only method/url/status' do
      logged = []
      %i(debug info warn error fatal).each do |lvl|
        allow(Chef::Log).to receive(lvl) { |msg = nil, &blk| logged << (msg || blk&.call).to_s }
      end
      body = '{"privateCert":"-----BEGIN PRIVATE KEY-----abc","accessToken":"jwt.jwt.jwt"}'
      response = Net::HTTPOK.new('1.1', '200', 'OK')
      allow(response).to receive(:body).and_return(body)
      described_class.handle_response('https://h/api', response)
      all = logged.join("\n")
      expect(all).not_to include('BEGIN PRIVATE KEY')
      expect(all).not_to include('jwt.jwt.jwt')
      expect(all).to include('200')
    end
  end
end
