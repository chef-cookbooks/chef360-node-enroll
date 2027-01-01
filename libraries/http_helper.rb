require 'net/http'
require 'json'
require 'openssl'
require 'chef/util/path_helper'

module HTTPHelper
  class << self
    # Function to get a new access token using a refresh token
    # Helper function to create a new access token from provided access_key and secret_key
    def get_new_access_token(access_key, secret_key, chef_platform_url, api_port, ssl_mode, root_ca = nil)
      url = "#{chef_platform_url}:#{api_port}/platform/user-accounts/v1/user/api-token/login"
      payload = { 'accessKey' => access_key, 'secretKey' => secret_key, 'state' => 'random-string' }
      uri = URI.parse(url)
      header = { 'Content-Type': 'application/json' }
      http = build_http(uri, ssl_mode, root_ca)
      request = Net::HTTP::Post.new(uri.request_uri, header)
      request.body = payload.to_json
      response = http.request(request)
      response = handle_response(url, response)
      data = JSON.parse(response.body)
      oauth_code = data['item']['oauthCode']

      url = "#{chef_platform_url}:#{api_port}/platform/user-accounts/v1/user/api-token/jwt"
      payload = { 'oauthCode' => oauth_code, 'state' => 'random-string' }
      uri = URI.parse(url)
      header = { 'Content-Type': 'application/json' }
      http = build_http(uri, ssl_mode, root_ca)
      request = Net::HTTP::Post.new(uri.request_uri, header)
      request.body = payload.to_json
      response = http.request(request)
      response = handle_response(url, response)
      data = JSON.parse(response.body)
      access_token = data['item']['accessToken']
      refresh_token = data['item']['refreshToken']
      [access_token, refresh_token]
    end

    def http_request(url, payload, http_method, access_token = nil, ssl_mode = :verify_none, root_ca = nil)
      uri = URI.parse(url)
      http = build_http(uri, ssl_mode, root_ca)
      request = if http_method == 'put'
                  Net::HTTP::Put.new(uri.request_uri)
                else
                  Net::HTTP::Post.new(uri.request_uri)
                end
      request['Content-Type'] = 'application/json'
      request['Authorization'] = "Bearer #{access_token}" if access_token
      request.body = payload.to_json
      response = http.request(request)
      response = handle_response(url, response)

      JSON.parse(response.body)
    end

    # Accepts a Symbol or String (the resource property is a Symbol).
    def verify_peer?(ssl_mode)
      ssl_mode.to_s == 'verify_peer'
    end

    # Certificate store for :verify_peer, built like chef-client's own HTTPS
    # (Chef::HTTP::DefaultSSLPolicy#set_custom_certs): system default paths plus
    # every *.crt / *.pem in Chef::Config[:trusted_certs_dir], plus the optional root_ca.
    # An unreadable/invalid cert file is skipped with a warning, never raised.
    def build_cert_store(root_ca = nil)
      store = OpenSSL::X509::Store.new
      store.set_default_paths
      dir = Chef::Config[:trusted_certs_dir]
      if dir && !dir.to_s.empty?
        pattern = ::File.join(Chef::Util::PathHelper.escape_glob_dir(dir), '*.{crt,pem}')
        Dir.glob(pattern).sort.each do |file|
          add_cert_pem(store, ::File.binread(file), file)
        rescue StandardError => e
          Chef::Log.warn("Skipping trusted cert #{file}: #{e.class}")
        end
      end
      add_cert_pem(store, root_ca, 'root_ca property') if root_ca && !root_ca.to_s.strip.empty?
      store
    end

    # A PEM file may hold a bundle, so add each certificate in it.
    def add_cert_pem(store, pem, origin)
      certs = pem.to_s.scan(/-----BEGIN CERTIFICATE-----.+?-----END CERTIFICATE-----/m)
      raise OpenSSL::X509::CertificateError, 'no certificate found' if certs.empty?

      certs.each do |c|
        store.add_cert(OpenSSL::X509::Certificate.new(c))
      rescue OpenSSL::X509::StoreError => e
        raise unless e.message.include?('already in hash table') # duplicate is harmless
      end
    rescue OpenSSL::X509::CertificateError => e
      Chef::Log.warn("Skipping cert from #{origin}: #{e.class}")
    end

    def build_http(uri, ssl_mode, root_ca = nil)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == 'https')
      if verify_peer?(ssl_mode)
        http.verify_mode = OpenSSL::SSL::VERIFY_PEER
        http.cert_store = build_cert_store(root_ca)
      else
        http.verify_mode = OpenSSL::SSL::VERIFY_NONE
      end
      http
    end

    def handle_response(url, response)
      max_retries = 3
      attempts = 0

      begin
        case response
        when Net::HTTPSuccess
          Chef::Log.debug("HTTP #{response.code} from #{url}")
        else
          Chef::Log.error("HTTP Error: #{response.code} #{response.message} for #{url}")
          raise SocketError
        end
        response
      rescue SocketError, Timeout::Error => e
        attempts += 1
        if attempts < max_retries
          Chef::Log.warn("#{url} failed. Retrying...(attempt #{attempts})")
          retry
        else
          Chef::Log.fatal("#{url} failed. Stopping Chef client")
          raise "Failed after #{max_retries} attempts: #{e.message} for API: #{url}"
        end
      rescue StandardError => e
        Chef::Log.fatal("An error occurred for API #{url}: #{e.message}")
        raise "An error occurred for API #{url}: #{e.message}"
      end
    end
  end
end
