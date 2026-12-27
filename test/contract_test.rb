require "test_helper"
require "features_test"
require "bcrypt"
require "mail"
require "rack/mock"
require "rotp"

Mail.defaults { delivery_method :test }

# Makes requests to an actual app, and verifies that responses match the documentation.
class ContractTest < OpenAPITest
  PASSWORD = "secret123"
  PASSWORD_HASH = BCrypt::Password.create(PASSWORD, cost: BCrypt::Engine::MIN_COST)
  OTP_KEY = "a" * 32
  JWT_SECRET = "s" * 64
  ORIGIN = "http://example.com"

  # JSON scenarios run with session stored either in a cookie or in JWT
  MODES = [:html, :json, :jwt]

  LOGGED_IN = { account_id: 1, authenticated_by: ["password"] }
  TOTP_AUTHENTICATED = { account_id: 1, authenticated_by: ["password", "totp"] }
  SMS_AUTHENTICATED = { account_id: 1, authenticated_by: ["password", "sms_code"] }
  RECOVERY_CODE_AUTHENTICATED = { account_id: 1, authenticated_by: ["password", "recovery_code"] }
  WEBAUTHN_AUTHENTICATED = { account_id: 1, authenticated_by: ["password", "webauthn"] }

  LOGIN = { "login" => "user@example.com" }
  CREDENTIALS = { **LOGIN, "password" => PASSWORD }
  NEW_PASSWORD = { "password" => "newsecret123", "password-confirm" => "newsecret123" }
  WRONG_PASSWORD = { "password" => "wrong" }

  SCENARIOS = Hash.new { |hash, path| hash[path] = [] }

  # Status is the one expected for JSON requests. The block prepares the
  # database, and can return additional params.
  def self.scenario(path, status, name, *features, params: {}, session: {}, modes: MODES, config: nil, **options, &setup)
    SCENARIOS[path] << status

    modes.each do |mode|
      define_method(:"test_#{path}_#{name.tr(" ", "_")}_#{mode}") do
        session = session.dup
        start_app(*features, mode:, options:, &config)
        extra_params = instance_exec(session, &setup) if setup

        response = request(:post, path, { **params, **(extra_params.is_a?(Hash) ? extra_params : {}) }, session:)

        assert_equal status, response.status, response.body unless mode == :html
      end
    end
  end

  # ---- login and logout

  scenario "/login", 200, "success", :login, params: CREDENTIALS
  scenario "/login", 200, "multi phase", :login, params: LOGIN, config: -> { use_multi_phase_login? true }
  scenario "/login", 401, "no matching login", :login, params: { **CREDENTIALS, "login" => "nobody@example.com" }
  scenario "/login", 401, "invalid password", :login, params: { **CREDENTIALS, **WRONG_PASSWORD }
  scenario "/login", 403, "unverified account", :login, :verify_account, params: { **CREDENTIALS, "login" => "unverified@example.com" }
  scenario "/login", 403, "locked out", :login, :lockout, params: CREDENTIALS do
    lock_out
    nil
  end
  scenario "/login", 400, "expired password", :login, :password_expiration, params: CREDENTIALS do
    db[:account_password_change_times].insert(id: 1, changed_at: Time.now - 200 * 86400)
  end
  scenario "/login", 400, "expired account", :login, :account_expiration, params: CREDENTIALS do
    db[:account_activity_times].insert(id: 1, last_activity_at: Time.now, last_login_at: Time.now - 200 * 86400)
  end

  scenario "/logout", 200, "logged in", :logout, session: LOGGED_IN
  scenario "/logout", 200, "logged out", :logout

  # ---- account management

  scenario "/create-account", 200, "success", :create_account,
    params: { "login" => "new@example.com", "login-confirm" => "new@example.com", "password" => PASSWORD, "password-confirm" => PASSWORD }
  scenario "/create-account", 200, "verification", :verify_account, params: { "login" => "new@example.com" }
  scenario "/create-account", 422, "existing account", :create_account,
    params: { **LOGIN, "login-confirm" => "user@example.com", "password" => PASSWORD, "password-confirm" => PASSWORD }
  scenario "/create-account", 403, "existing unverified account", :verify_account,
    params: { "login" => "unverified@example.com" }

  scenario "/verify-account", 200, "success", :verify_account, params: { "password" => PASSWORD, "password-confirm" => PASSWORD } do
    create_token(:account_verification_keys, "key", id: 2)
  end
  scenario "/verify-account", 401, "invalid key", :verify_account, params: { "key" => "2_invalid" }, modes: [:json, :jwt]
  scenario "/verify-account", 422, "invalid password", :verify_account, params: { "password" => "", "password-confirm" => "" } do
    create_token(:account_verification_keys, "key", id: 2)
  end

  scenario "/verify-account-resend", 200, "success", :verify_account, params: { "login" => "unverified@example.com" } do
    db[:account_verification_keys].insert(id: 2, key: "abc", email_last_sent: Time.now - 9999)
  end
  scenario "/verify-account-resend", 400, "email recently sent", :verify_account, params: { "login" => "unverified@example.com" } do
    db[:account_verification_keys].insert(id: 2, key: "abc", email_last_sent: Time.now)
  end
  scenario "/verify-account-resend", 401, "no matching login", :verify_account, params: { "login" => "nobody@example.com" }

  scenario "/change-login", 200, "success", :change_login, session: LOGGED_IN,
    params: { "login" => "new@example.com", "login-confirm" => "new@example.com", "password" => PASSWORD }
  scenario "/change-login", 200, "verification", :verify_login_change, session: LOGGED_IN,
    params: { "login" => "new@example.com", "password" => PASSWORD }
  scenario "/change-login", 401, "invalid password", :change_login, session: LOGGED_IN, params: WRONG_PASSWORD
  scenario "/change-login", 422, "same login", :change_login, session: LOGGED_IN,
    params: { **CREDENTIALS, "login-confirm" => "user@example.com" }

  scenario "/verify-login-change", 200, "success", :verify_login_change do
    create_token(:account_login_change_keys, "key", login: "new@example.com")
  end
  scenario "/verify-login-change", 401, "invalid key", :verify_login_change, params: { "key" => "1_invalid" }, modes: [:json, :jwt]

  scenario "/change-password", 200, "success", :change_password, session: LOGGED_IN,
    params: { "password" => PASSWORD, "new-password" => "newsecret123", "password-confirm" => "newsecret123" }
  scenario "/change-password", 401, "invalid password", :change_password, session: LOGGED_IN, params: WRONG_PASSWORD
  scenario "/change-password", 422, "passwords do not match", :change_password, session: LOGGED_IN,
    params: { "password" => PASSWORD, "new-password" => "newsecret123", "password-confirm" => "other" }
  scenario "/change-password", 400, "not changeable yet", :change_password, :password_expiration, session: LOGGED_IN,
    params: { "password" => PASSWORD }, config: -> { allow_password_change_after 3600 } do
    db[:account_password_change_times].insert(id: 1, changed_at: Time.now)
  end

  scenario "/reset-password-request", 200, "success", :reset_password, params: LOGIN
  scenario "/reset-password-request", 401, "no matching login", :reset_password, params: { "login" => "nobody@example.com" }
  scenario "/reset-password-request", 403, "unverified account", :reset_password, :verify_account, params: { "login" => "unverified@example.com" }
  scenario "/reset-password-request", 400, "email recently sent", :reset_password, params: LOGIN do
    create_token(:account_password_reset_keys, "key", email_last_sent: Time.now)
    nil
  end

  scenario "/reset-password", 200, "success", :reset_password, params: NEW_PASSWORD do
    create_token(:account_password_reset_keys, "key")
  end
  scenario "/reset-password", 200, "autologin", :reset_password, params: NEW_PASSWORD, config: -> { reset_password_autologin? true } do
    create_token(:account_password_reset_keys, "key")
  end
  scenario "/reset-password", 401, "invalid key", :reset_password, params: { "key" => "1_invalid" }, modes: [:json, :jwt]
  scenario "/reset-password", 422, "invalid password", :reset_password, params: { "password" => "", "password-confirm" => "" } do
    create_token(:account_password_reset_keys, "key")
  end

  scenario "/close-account", 200, "success", :close_account, session: LOGGED_IN, params: { "password" => PASSWORD }
  scenario "/close-account", 401, "invalid password", :close_account, session: LOGGED_IN, params: WRONG_PASSWORD

  scenario "/confirm-password", 200, "success", :confirm_password, session: LOGGED_IN, params: { "password" => PASSWORD }
  scenario "/confirm-password", 401, "invalid password", :confirm_password, session: LOGGED_IN, params: WRONG_PASSWORD

  scenario "/remember", 200, "success", :remember, session: LOGGED_IN, params: { "remember" => "remember" }
  scenario "/remember", 422, "invalid param", :remember, session: LOGGED_IN, params: { "remember" => "invalid" }

  scenario "/email-auth-request", 200, "success", :email_auth, params: LOGIN
  scenario "/email-auth-request", 401, "no matching login", :email_auth, params: { "login" => "nobody@example.com" }
  scenario "/email-auth-request", 400, "email recently sent", :email_auth, params: LOGIN do
    create_token(:account_email_auth_keys, "key", email_last_sent: Time.now)
    nil
  end

  scenario "/email-auth", 200, "success", :email_auth do
    create_token(:account_email_auth_keys, "key")
  end
  scenario "/email-auth", 401, "invalid key", :email_auth, params: { "key" => "1_invalid" }, modes: [:json, :jwt]

  scenario "/unlock-account-request", 200, "success", :lockout, params: LOGIN do
    lock_out
    nil
  end
  scenario "/unlock-account-request", 401, "no matching login", :lockout, params: { "login" => "nobody@example.com" }

  scenario "/unlock-account", 200, "success", :lockout do
    lock_out
  end
  scenario "/unlock-account", 401, "invalid password", :lockout, params: WRONG_PASSWORD, config: -> { unlock_account_requires_password? true } do
    lock_out
  end
  scenario "/unlock-account", 401, "invalid key", :lockout, params: { "key" => "1_invalid" }, modes: [:json, :jwt]

  # ---- multifactor authentication

  scenario "/multifactor-manage", 200, "success", :otp, session: LOGGED_IN, modes: [:json, :jwt]
  scenario "/multifactor-auth", 200, "success", :otp, session: LOGGED_IN, modes: [:json, :jwt] do
    setup_otp
  end
  scenario "/multifactor-auth", 403, "not setup", :otp, session: LOGGED_IN, modes: [:json, :jwt]
  scenario "/multifactor-disable", 200, "success", :otp, session: TOTP_AUTHENTICATED, params: { "password" => PASSWORD } do
    setup_otp
  end
  scenario "/multifactor-disable", 401, "invalid password", :otp, session: TOTP_AUTHENTICATED, params: WRONG_PASSWORD do
    setup_otp
  end

  scenario "/otp-setup", 422, "first step", :otp, session: LOGGED_IN
  scenario "/otp-setup", 200, "success", :otp, session: LOGGED_IN, params: { "password" => PASSWORD }, modes: [:json, :jwt] do |session|
    secrets = JSON.parse(request(:post, "/otp-setup", {}, session:).body).slice("otp_secret", "otp_raw_secret")
    { **secrets, "otp" => ROTP::TOTP.new(secrets.fetch("otp_secret")).now }
  end
  scenario "/otp-setup", 401, "invalid password", :otp, session: LOGGED_IN, params: WRONG_PASSWORD do
    { "otp_secret" => otp_secret, "otp_raw_secret" => OTP_KEY }
  end
  scenario "/otp-setup", 401, "invalid code without raw secret", :otp, session: LOGGED_IN,
    params: { "password" => PASSWORD, "otp_secret" => OTP_KEY, "otp" => "1" }, config: -> { otp_keys_use_hmac? false }
  scenario "/otp-setup", 400, "already setup", :otp, session: TOTP_AUTHENTICATED do
    setup_otp
  end

  scenario "/otp-auth", 200, "success", :otp, session: LOGGED_IN do
    setup_otp
    { "otp" => otp_code }
  end
  scenario "/otp-auth", 401, "invalid code", :otp, session: LOGGED_IN, params: { "otp" => "1" } do
    setup_otp
  end
  scenario "/otp-auth", 403, "locked out", :otp, session: LOGGED_IN, params: { "otp" => "1" } do
    setup_otp num_failures: 5
  end
  scenario "/otp-auth", 403, "already authenticated", :otp, session: TOTP_AUTHENTICATED do
    setup_otp
  end

  scenario "/otp-disable", 200, "success", :otp, session: TOTP_AUTHENTICATED, params: { "password" => PASSWORD } do
    setup_otp
  end
  scenario "/otp-disable", 401, "invalid password", :otp, session: TOTP_AUTHENTICATED, params: WRONG_PASSWORD do
    setup_otp
  end

  scenario "/otp-unlock", 200, "successful step", :otp_unlock, session: LOGGED_IN do
    setup_otp num_failures: 5
    { "otp" => otp_code }
  end
  scenario "/otp-unlock", 200, "unlocked", :otp_unlock, session: LOGGED_IN, config: -> { otp_unlock_auths_required 1 } do
    setup_otp num_failures: 5
    { "otp" => otp_code }
  end
  scenario "/otp-unlock", 403, "invalid code", :otp_unlock, session: LOGGED_IN, params: { "otp" => "1" } do
    setup_otp num_failures: 5
  end
  scenario "/otp-unlock", 403, "not yet available", :otp_unlock, session: LOGGED_IN, params: { "otp" => "1" } do
    setup_otp num_failures: 5
    db[:account_otp_unlocks].insert(id: 1, num_successes: 1, next_auth_attempt_after: Time.now + 60)
  end
  scenario "/otp-unlock", 403, "not locked out", :otp_unlock, session: LOGGED_IN do
    setup_otp
  end

  scenario "/recovery-codes", 200, "view", :recovery_codes, session: RECOVERY_CODE_AUTHENTICATED, params: { "password" => PASSWORD } do
    db[:account_recovery_codes].insert(id: 1, code: "abc")
  end
  scenario "/recovery-codes", 200, "add", :recovery_codes, session: LOGGED_IN, params: { "password" => PASSWORD, "add" => true }
  scenario "/recovery-codes", 401, "invalid password", :recovery_codes, session: LOGGED_IN, params: WRONG_PASSWORD
  scenario "/recovery-codes", 403, "not setup", :recovery_codes, :otp, session: LOGGED_IN

  scenario "/recovery-auth", 200, "success", :recovery_codes, session: LOGGED_IN, params: { "recovery-code" => "abc" } do
    db[:account_recovery_codes].insert(id: 1, code: "abc")
  end
  scenario "/recovery-auth", 401, "invalid code", :recovery_codes, session: LOGGED_IN, params: { "recovery-code" => "invalid" } do
    db[:account_recovery_codes].insert(id: 1, code: "abc")
  end

  scenario "/sms-setup", 200, "success", :sms_codes, session: LOGGED_IN, params: { "password" => PASSWORD, "sms-phone" => "1234567890" }
  scenario "/sms-setup", 401, "invalid password", :sms_codes, session: LOGGED_IN, params: WRONG_PASSWORD
  scenario "/sms-setup", 422, "invalid phone", :sms_codes, session: LOGGED_IN, params: { "password" => PASSWORD, "sms-phone" => "1" }

  scenario "/sms-confirm", 200, "success", :sms_codes, session: LOGGED_IN, params: { "sms-code" => "123456" } do
    setup_sms code: "123456", num_failures: nil
  end
  scenario "/sms-confirm", 401, "invalid code", :sms_codes, session: LOGGED_IN, params: { "sms-code" => "1" } do
    setup_sms code: "123456", num_failures: nil
  end

  scenario "/sms-request", 200, "success", :sms_codes, session: LOGGED_IN do
    setup_sms
  end
  scenario "/sms-request", 403, "not setup", :sms_codes, session: LOGGED_IN

  scenario "/sms-auth", 200, "success", :sms_codes, session: LOGGED_IN, params: { "sms-code" => "123456" } do
    setup_sms code: "123456"
  end
  scenario "/sms-auth", 401, "invalid code", :sms_codes, session: LOGGED_IN, params: { "sms-code" => "1" } do
    setup_sms code: "123456"
  end
  scenario "/sms-auth", 401, "no current code", :sms_codes, session: LOGGED_IN do
    setup_sms
  end

  scenario "/sms-disable", 200, "success", :sms_codes, session: SMS_AUTHENTICATED, params: { "password" => PASSWORD } do
    setup_sms
  end
  scenario "/sms-disable", 401, "invalid password", :sms_codes, session: SMS_AUTHENTICATED, params: WRONG_PASSWORD do
    setup_sms
  end

  # ---- WebAuthn

  scenario "/webauthn-setup", 422, "first step", :webauthn, session: LOGGED_IN, params: { "password" => PASSWORD }
  scenario "/webauthn-setup", 401, "first step without password", :webauthn, session: LOGGED_IN
  scenario "/webauthn-setup", 200, "success", :webauthn, session: LOGGED_IN, params: { "password" => PASSWORD }, modes: [:json, :jwt] do |session|
    webauthn_setup_params("/webauthn-setup", session:)
  end

  scenario "/webauthn-auth", 422, "first step", :webauthn, session: LOGGED_IN do
    setup_webauthn
  end
  scenario "/webauthn-auth", 200, "success", :webauthn, session: LOGGED_IN, modes: [:json, :jwt] do |session|
    setup_webauthn
    webauthn_auth_params("/webauthn-auth", session:)
  end
  scenario "/webauthn-auth", 403, "not setup", :webauthn, session: LOGGED_IN

  scenario "/webauthn-remove", 422, "first step", :webauthn, session: WEBAUTHN_AUTHENTICATED do
    setup_webauthn
  end
  scenario "/webauthn-remove", 200, "success", :webauthn, session: WEBAUTHN_AUTHENTICATED, params: { "password" => PASSWORD } do
    { "webauthn_remove" => setup_webauthn }
  end
  scenario "/webauthn-remove", 401, "invalid password", :webauthn, session: WEBAUTHN_AUTHENTICATED, params: WRONG_PASSWORD do
    { "webauthn_remove" => setup_webauthn }
  end

  scenario "/webauthn-login", 422, "first step", :webauthn_login, params: LOGIN do
    setup_webauthn
  end
  scenario "/webauthn-login", 422, "first step without login", :webauthn_autofill
  scenario "/webauthn-login", 200, "success", :webauthn_login, params: LOGIN, modes: [:json, :jwt] do |session|
    setup_webauthn
    webauthn_auth_params("/webauthn-login", LOGIN, session:)
  end
  scenario "/webauthn-login", 401, "no matching login", :webauthn_login, params: { "login" => "nobody@example.com" }

  scenario "/verify-account", 422, "WebAuthn first step", :webauthn_verify_account do
    db[:account_password_hashes].where(id: 2).delete
    create_token(:account_verification_keys, "key", id: 2)
  end
  scenario "/verify-account", 200, "WebAuthn success", :webauthn_verify_account, modes: [:json, :jwt] do |session|
    db[:account_password_hashes].where(id: 2).delete
    token = create_token(:account_verification_keys, "key", id: 2)
    { **token, **webauthn_setup_params("/verify-account", token, session:) }
  end

  # ---- JWT refresh

  scenario "/jwt-refresh", 200, "success", :login, :jwt_refresh, session: LOGGED_IN, modes: [:jwt] do
    JSON.parse(request(:post, "/login", CREDENTIALS).body).slice("refresh_token")
  end
  scenario "/jwt-refresh", 400, "invalid refresh token", :jwt_refresh, session: LOGGED_IN, params: { "refresh_token" => "invalid" }, modes: [:jwt]
  scenario "/jwt-refresh", 401, "no access token", :jwt_refresh, params: { "refresh_token" => "invalid" }, modes: [:jwt]

  def test_scenarios_cover_all_json_routes
    paths = FeaturesTest.paths(:json).values.flatten

    assert_empty paths - SCENARIOS.keys
    assert_empty paths.reject { |path| SCENARIOS[path].include?(200) }
    assert_empty paths.reject { |path| SCENARIOS[path].any? { |status| status >= 400 } } - ["/logout", "/multifactor-manage"]
  end

  def test_login_required
    [:html, :json, :jwt].each do |mode|
      start_app(*all_features, mode:)

      @documentation["paths"].each do |path, operations|
        operations.each do |verb, operation|
          response = request(verb.to_sym, path)
          login_required = (mode == :html ? @session.to_s : response.body).include?("Please login to continue")
          documented = operation["responses"].values.any? { |response| response["description"].include?("login required") }

          assert_equal documented, login_required, "#{mode} #{verb} #{path}"
        end
      end
    end
  end

  def test_invalid_jwt
    start_app(*all_features, mode: :jwt)

    @documentation["paths"].each do |path, operations|
      next unless operations["post"]["security"]

      { "invalid" => "invalid JWT", encode_jwt({ exp: Time.now.to_i - 60 }) => "expired JWT" }.each do |token, error|
        response = request(:post, path, token:)

        assert_equal 400, response.status
        assert_includes response.body, error
      end
    end
  end

  def test_pages_when_logged_in
    start_app(*all_features, mode: :html)

    @documentation["paths"].each do |path, operations|
      request(:get, path, session: LOGGED_IN) if operations.key?("get")
    end
  end

  def test_single_error_status
    [:json, :jwt].each do |mode|
      start_app(:login, :webauthn, mode:) do
        json_response_custom_error_status? false
        json_response_error_status 418
      end

      assert_equal 418, request(:post, "/login", { **CREDENTIALS, **WRONG_PASSWORD }).status
      assert_equal 418, request(:post, "/webauthn-setup", session: LOGGED_IN).status
      assert_equal 418, request(:post, "/webauthn-setup").status
    end
  end

  # tokens are returned only in the Authorization header
  def test_jwt_without_refresh
    start_app(:login, :close_account, :password_expiration, :jwt, mode: :jwt)

    response = request(:post, "/login", CREDENTIALS)
    assert_equal 200, response.status
    assert_equal 200, request(:post, "/close-account", { "password" => PASSWORD }, token: response["authorization"]).status

    response = request(:post, "/close-account", token: encode_jwt({ exp: Time.now.to_i - 60 }))
    assert_equal 400, response.status
  end

  # refresh token and credential options are both returned with the same status
  def test_additional_data_with_single_error_status
    [:json, :jwt].each do |mode|
      start_app(:webauthn_login, :password_expiration, mode:) do
        json_response_custom_error_status? false
        webauthn_login_user_verification_additional_factor? true
      end
      setup_webauthn
      db[:account_password_change_times].insert(id: 1, changed_at: Time.now - 200 * 86400)

      session = {}
      params = webauthn_auth_params("/webauthn-login", LOGIN, session:)
      response = request(:post, "/webauthn-login", { **LOGIN, **params }, session:)

      assert_equal 400, response.status
      assert_includes response.body, "expired"
    end
  end if supported?(:webauthn)

  private

  attr_reader :db, :mode

  def start_app(*features, mode:, options: {}, &config)
    @mode = mode
    @webauthn_client = nil
    db = @db = create_database
    features |= [:json] if mode == :json
    features |= [:jwt_refresh] if mode == :jwt && !features.include?(:jwt)

    @auth_class = auth_class(*features) do
      db db
      convert_token_id_to_integer? true
      check_csrf? false
      password_hash_cost BCrypt::Engine::MIN_COST if features.include?(:login_password_requirements_base)
      jwt_secret JWT_SECRET if mode == :jwt
      sms_send { |*| } if features.include?(:sms_codes)
      instance_exec(&config) if config
    end

    @app = @auth_class.roda_class
    @app.plugin :render, layout: false
    @app.route { |r| r.rodauth; nil }

    @documentation = JSON.parse(Rodauth::OpenAPI.new(@auth_class, json: mode != :html, **options).to_json)
    @document = JSONSchemer.openapi(@documentation)
  end

  def all_features
    FeaturesTest::PATHS.keys.select { |feature| self.class.supported?(feature) } - [:jwt_refresh]
  end

  def request(verb, path, params = {}, session: {}, token: nil)
    session = Marshal.load(Marshal.dump(session)) # requests modify the session
    env = { method: verb.to_s.upcase }

    if mode == :html
      env[:params] = params.transform_values { |value| value.is_a?(Hash) ? JSON.generate(value) : value.to_s }
    else
      env.merge!(input: JSON.generate(params), "CONTENT_TYPE" => "application/json")
    end

    if mode == :jwt && (token || session.any?)
      env["HTTP_AUTHORIZATION"] = "Bearer #{token || encode_jwt(session)}"
      session = {}
    end

    # HTML forms store the token in session
    if mode == :html && verb == :post && params["key"]
      session.merge!(SESSION_KEYS.fetch(path) => params["key"])
      env[:params].delete("key")
    end

    @session = session
    response = Rack::MockRequest.new(@app).request(env.delete(:method), "#{ORIGIN}#{path}", { "rack.session" => session, **env })
    @session = decode_jwt(response["authorization"]) if mode == :jwt && response["authorization"]
    assert_documented verb, path, env[:params] || params, response
    response
  end

  SESSION_KEYS = {
    "/verify-account"      => :verify_account_key,
    "/verify-login-change" => :verify_login_change_key,
    "/reset-password"      => :reset_password_key,
    "/email-auth"          => :email_auth_key,
    "/unlock-account"      => :unlock_account_key,
  }

  def encode_jwt(session)
    JWT.encode({ exp: Time.now.to_i + 60, **session }, JWT_SECRET, "HS256")
  end

  def decode_jwt(token)
    JWT.decode(token, JWT_SECRET, true, algorithm: "HS256").first.transform_keys(&:to_sym)
  end

  def assert_documented(verb, path, params, response)
    operation = @documentation.dig("paths", path, verb.to_s)
    message = "#{mode} #{verb} #{path}: #{response.status} #{response.body[0, 300] unless mode == :html}"

    assert_empty params.keys - documented_params(operation), message
    assert_includes operation["responses"].keys, response.status.to_s, message
    assert_documented_body path, response, message unless mode == :html
  end

  def assert_documented_body(path, response, message)
    documentation = @documentation.dig("paths", path, "post", "responses", response.status.to_s)
    assert_equal documentation["content"].keys, [response["content-type"]], message

    body = JSON.parse(response.body)
    schema = documentation["content"].values.first["schema"]
    pointer = ["paths", path, "post", "responses", response.status.to_s, "content", response["content-type"], "schema"]
    pointer = pointer.map { |key| key.gsub("/", "~1") }.join("/")

    assert_empty @document.ref("#/#{pointer}").validate(body).map { |error| error["error"] }, message
    assert_empty body.keys - schema_properties(schema), message

    if documentation.dig("headers", "Authorization")
      assert_includes response.headers, "authorization", message
    end
  end

  def schema_properties(schema)
    schema = @documentation.dig(*schema["$ref"].delete_prefix("#/").split("/")) if schema["$ref"]

    schema.fetch("properties", {}).keys + schema.fetch("allOf", []).flat_map { |subschema| schema_properties(subschema) }
  end

  def documented_params(operation)
    query_params = operation.fetch("parameters", []).map { |param| param["name"] }
    body_params = operation.fetch("requestBody", { "content" => {} })["content"].values.flat_map { |content| content["schema"]["properties"].keys }

    query_params + body_params
  end

  # ---- database state

  def create_token(table, param, id: 1, **values)
    row = { id:, key: "abc", **values }
    row[:deadline] = Time.now + 9999 if db[table].columns.include?(:deadline)
    db[table].insert(row)

    { param => "#{id}_#{rodauth.compute_hmac("abc")}" }
  end

  def lock_out
    create_token(:account_lockouts, "key")
  end

  def setup_otp(num_failures: 0)
    db[:account_otp_keys].insert(id: 1, key: OTP_KEY, num_failures:, last_use: Time.now - 9999)
  end

  def otp_secret
    rodauth.send(:otp_hmac_secret, OTP_KEY)
  end

  def otp_code
    ROTP::TOTP.new(otp_secret).now
  end

  def setup_sms(code: nil, num_failures: 0)
    db[:account_sms_codes].insert(id: 1, phone_number: "1234567890", code:, num_failures:, code_issued_at: Time.now)
  end

  def setup_webauthn
    credential = WebAuthn::Credential.from_create(webauthn_client.create(rp_id: "example.com"))
    db[:account_webauthn_keys].insert(account_id: 1, webauthn_id: credential.id, public_key: credential.public_key, sign_count: 0, last_use: Time.now)
    credential.id
  end

  def webauthn_client
    require "webauthn/fake_client"
    @webauthn_client ||= WebAuthn::FakeClient.new(ORIGIN)
  end

  def webauthn_setup_params(path, params = {}, session:)
    webauthn_params("webauthn_setup", path, params, session:) do |challenge|
      webauthn_client.create(challenge:, rp_id: "example.com")
    end
  end

  def webauthn_auth_params(path, params = {}, session:)
    webauthn_params("webauthn_auth", path, params, session:) do |challenge|
      webauthn_client.get(challenge:, rp_id: "example.com", user_verified: true)
    end
  end

  # Receives challenge in the first step, and returns params for the second one.
  # The challenge is also stored in the session, which needs to be carried over.
  def webauthn_params(name, path, params, session:)
    body = JSON.parse(request(:post, path, params, session:).body)
    session.replace(@session)
    credential = yield body.fetch("#{name}_challenge")

    { name => credential, **body.slice("#{name}_challenge", "#{name}_challenge_hmac") }
  end

  def rodauth
    @auth_class.new(@app.new({ "rack.session" => {} }))
  end

  def create_database
    db = Sequel.connect(RUBY_ENGINE == "jruby" ? "jdbc:sqlite::memory:" : "sqlite::memory:", max_connections: 1)

    db.create_table(:accounts) { primary_key :id; String :email, unique: true; Integer :status_id }
    db.create_table(:account_password_hashes) { Integer :id, primary_key: true; String :password_hash }
    [:account_password_reset_keys, :account_email_auth_keys, :account_lockouts].each do |table|
      db.create_table(table) { Integer :id, primary_key: true; String :key; DateTime :deadline; DateTime :email_last_sent }
    end
    db.create_table(:account_verification_keys) { Integer :id, primary_key: true; String :key; DateTime :requested_at; DateTime :email_last_sent }
    db.create_table(:account_login_change_keys) { Integer :id, primary_key: true; String :key; String :login; DateTime :deadline }
    db.create_table(:account_login_failures) { Integer :id, primary_key: true; Integer :number, default: 1 }
    db.create_table(:account_remember_keys) { Integer :id, primary_key: true; String :key; DateTime :deadline }
    db.create_table(:account_jwt_refresh_keys) { primary_key :id; Integer :account_id; String :key; DateTime :deadline }
    db.create_table(:account_activity_times) { Integer :id, primary_key: true; DateTime :last_activity_at; DateTime :last_login_at; DateTime :expired_at }
    db.create_table(:account_password_change_times) { Integer :id, primary_key: true; DateTime :changed_at }
    db.create_table(:account_otp_keys) { Integer :id, primary_key: true; String :key; Integer :num_failures, default: 0; DateTime :last_use }
    db.create_table(:account_otp_unlocks) { Integer :id, primary_key: true; Integer :num_successes, default: 1; DateTime :next_auth_attempt_after }
    db.create_table(:account_sms_codes) { Integer :id, primary_key: true; String :phone_number; Integer :num_failures; String :code; DateTime :code_issued_at }
    db.create_table(:account_recovery_codes) { Integer :id; String :code }
    db.create_table(:account_webauthn_user_ids) { Integer :id, primary_key: true; String :webauthn_id }
    db.create_table(:account_webauthn_keys) { Integer :account_id; String :webauthn_id; String :public_key; Integer :sign_count; DateTime :last_use }

    db[:accounts].import([:id, :email, :status_id], [[1, "user@example.com", 2], [2, "unverified@example.com", 1]])
    db[:account_password_hashes].import([:id, :password_hash], [[1, PASSWORD_HASH], [2, PASSWORD_HASH]])

    db
  end
end
