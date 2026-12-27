require "test_helper"

class GenerateTest < OpenAPITest
  def test_document_structure
    data = generate(:login)

    assert_equal "3.0.1", data[:openapi]
    assert_equal "Rodauth (HTML)", data[:info][:title]
    assert_equal Rodauth::VERSION, data[:info][:version]
    assert_equal ["Login"], data[:tags].map { |tag| tag[:name] }
    assert_equal ["/login"], data[:paths].keys
    assert_equal [:get, :post], data[:paths]["/login"].keys
  end

  def test_yaml_and_json_formats
    open_api = open_api(:login, :logout)
    expected = JSON.parse(JSON.generate(open_api.generate))

    assert_equal expected, JSON.parse(open_api.to_json)
    assert_equal expected, YAML.load(open_api.to_yaml)
    assert open_api.to_yaml.start_with?("openapi: 3.0.1\n")
  end

  def test_skips_features_without_documentation
    assert_equal ["/login"], generate(:login, :disallow_common_passwords)[:paths].keys
  end

  def test_removes_tags_without_routes
    data = generate(:login, :logout) { logout_route nil }

    assert_equal ["Login"], data[:tags].map { |tag| tag[:name] }
    assert_equal ["/login"], data[:paths].keys
  end

  def test_custom_route_and_prefix
    data = generate(:login) do
      prefix "/auth"
      login_route "sign-in"
    end

    assert_equal ["/auth/sign-in"], data[:paths].keys

    description = data[:paths]["/auth/sign-in"][:get][:description]
    assert_includes description, 'rodauth.login_route #=> "sign-in"'
    assert_includes description, 'rodauth.login_path #=> "/auth/sign-in"'
  end

  def test_named_configuration
    data = generate(:login, name: :admin)

    assert_includes data[:paths]["/login"][:get][:description], "rodauth(:admin).login_path"
  end
end

class ParametersTest < OpenAPITest
  def test_query_params
    route = generate(:reset_password)[:paths]["/reset-password"][:get]

    refute_includes route.keys, :requestBody
    assert_equal [{
      name: "key",
      in: "query",
      description: "Password reset token",
      required: true,
      style: "form",
      example: "{account_id}_{key_hmac}",
      schema: { type: "string" },
    }], route[:parameters]
  end

  def test_body_params
    route = generate(:login) { use_multi_phase_login? true }[:paths]["/login"][:post]

    refute_includes route.keys, :parameters
    assert_equal({
      content: {
        "application/x-www-form-urlencoded" => {
          schema: {
            type: "object",
            properties: {
              "login" => { type: "string", description: "Email address for the account", example: "user@example.com" },
              "password" => { type: "string", description: "Password for the account", example: "secret123" },
            },
            required: ["login"],
          },
        },
      },
      required: true,
    }, route[:requestBody])
  end

  def test_object_param
    property = -> (*features, **options) do
      find_param(generate(*features, **options)[:paths]["/webauthn-setup"][:post], "webauthn_setup")
    end

    assert_equal "string", property.(:webauthn)[:type]
    assert_equal "object", property.(:webauthn, :json, options: { json: true })[:type]
  end

  def test_custom_param_name
    data = generate(:login) { login_param "email" }

    assert_equal ["email", "password"], param_names(data[:paths]["/login"][:post])
  end

  def test_token_param_uses_token_separator
    data = generate(:reset_password) { token_separator "-" }
    route = data[:paths]["/reset-password"][:get]

    assert_equal "{account_id}-{key_hmac}", find_param(route, "key")[:example]
  end

  def test_enum_param
    route = generate(:remember)[:paths]["/remember"][:post]

    assert_equal ["remember", "forget", "disable"], find_param(route, "remember")[:enum]
  end

  def test_boolean_param
    route = generate(:logout, :active_sessions)[:paths]["/logout"][:post]

    assert_equal({ type: "boolean", enum: [true], example: true }, find_param(route, "global_logout").slice(:type, :enum, :example))
  end

  def test_multi_phase_login_makes_password_optional
    route = generate(:login) { use_multi_phase_login? true }[:paths]["/login"][:post]

    assert_equal false, find_param(route, "password")[:required]
  end

  def test_confirmation_params_depend_on_configuration
    route = generate(:create_account) do
      require_login_confirmation? true
      require_password_confirmation? true
    end[:paths]["/create-account"][:post]
    assert_equal ["login", "login-confirm", "password", "password-confirm"], param_names(route)

    route = generate(:create_account) do
      require_login_confirmation? false
      require_password_confirmation? false
    end[:paths]["/create-account"][:post]
    assert_equal ["login", "password"], param_names(route)
  end

  def test_account_without_password
    route = generate(:close_account)[:paths]["/close-account"][:post]
    assert_equal ["password"], param_names(route)
    assert_includes route[:responses].keys, 401

    route = generate(:close_account, options: { password: false })[:paths]["/close-account"][:post]
    refute_includes route.keys, :requestBody
    refute_includes route[:responses].keys, 401
  end

  def test_reset_password_params
    route = generate(:reset_password)[:paths]["/reset-password"][:post]
    assert_equal ["password", "password-confirm"], param_names(route)

    route = generate(:reset_password) { require_password_confirmation? false }[:paths]["/reset-password"][:post]
    assert_equal ["password"], param_names(route)
  end
end

class ResponsesTest < OpenAPITest
  def test_html_responses
    path = generate(:close_account)[:paths]["/close-account"]

    assert_equal({
      200 => { description: "close account form" },
      302 => { description: "login required" },
    }, path[:get][:responses])
    assert_equal({
      302 => { description: "account successfully closed, login required" },
      401 => { description: "invalid password" },
    }, path[:post][:responses])
  end

  def test_custom_error_status
    data = generate(:close_account) { invalid_password_error_status 422 }

    assert_equal [302, 422], data[:paths]["/close-account"][:post][:responses].keys.sort
  end

  def test_change_login_success
    responses = generate(:change_login)[:paths]["/change-login"][:post][:responses]
    assert_equal "successful login change, login required", responses[302][:description]

    responses = generate(:change_login, :json, options: { json: true })[:paths]["/change-login"][:post][:responses]
    assert_equal "successful login change", responses[200][:description]

    responses = generate(:verify_login_change, :json, options: { json: true })[:paths]["/change-login"][:post][:responses]
    assert_equal "successfully sent login change verification email", responses[200][:description]
  end

  def test_change_login_page_login_required
    responses = generate(:change_login)[:paths]["/change-login"][:get][:responses]

    assert_equal "login required", responses[302][:description]
  end

  def test_webauthn_login
    route = generate(:webauthn_login)[:paths]["/webauthn-login"][:post]
    assert_equal ["login", "webauthn_auth", "webauthn_auth_challenge", "webauthn_auth_challenge_hmac"], param_names(route)
    assert_equal [302], route[:responses].keys

    route = generate(:webauthn_login, :json, options: { json: true }) do
      json_response_custom_error_status? true
    end[:paths]["/webauthn-login"][:post]
    assert_equal [200, 401, 422], route[:responses].keys.sort
  end

  def test_verify_account_webauthn_error
    responses = generate(:verify_account) { verify_account_set_password? false }[:paths]["/verify-account"][:post][:responses]
    assert_equal [302], responses.keys

    responses = generate(:webauthn_verify_account)[:paths]["/verify-account"][:post][:responses]
    assert_equal "invalid WebAuthn credential data", responses[422][:description]
  end

  def test_errors_that_redirect
    {
      ["/unlock-account-request", "no matching login"] => :lockout,
      ["/verify-account-resend", "no matching login"]  => :verify_account,
      ["/sms-confirm", "invalid SMS code"]             => :sms_codes,
      ["/otp-unlock", "TOTP code invalid"]             => :otp_unlock,
    }.each do |(path, error), feature|
      responses = generate(feature)[:paths][path][:post][:responses]

      assert_equal [302], responses.keys
      assert_includes responses[302][:description], error
    end
  end

  def test_otp_disable_page
    responses = generate(:otp)[:paths]["/otp-disable"][:get][:responses]

    assert_equal "TOTP disable form", responses[200][:description]
    refute_includes responses[302][:description], "TOTP disable form"
  end

  def test_sms_codes_invalid_password
    ["/sms-setup", "/sms-disable"].each do |path|
      responses = generate(:sms_codes)[:paths][path][:post][:responses]
      assert_equal "invalid password", responses[401][:description]

      responses = generate(:sms_codes, options: { password: false })[:paths][path][:post][:responses]
      refute_includes responses.keys, 401
    end
  end

  def test_sms_setup_success
    responses = generate(:sms_codes, :json, options: { json: true })[:paths]["/sms-setup"][:post][:responses]

    assert_equal "SMS confirmation code successfully sent", responses[200][:description]
  end

  def test_create_account_existing_login
    responses = generate(:create_account)[:paths]["/create-account"][:post][:responses]
    assert_includes responses[422][:description], "already an account with this login"
    refute_includes responses.keys, 403

    responses = generate(:verify_account)[:paths]["/create-account"][:post][:responses]
    assert_equal "already an unverified account with this login", responses[403][:description]
  end

  def test_multi_phase_login
    responses = generate(:login) { use_multi_phase_login? true }[:paths]["/login"][:post][:responses]
    assert_equal "successful login", responses[302][:description]
    assert_equal "login recognized, password required", responses[200][:description]

    responses = generate(:login)[:paths]["/login"][:post][:responses]
    refute_includes responses.keys, 200
  end

  def test_unverified_account_error
    assert_unverified = -> (path, expected, *features) do
      responses = generate(*features)[:paths][path][:post][:responses]
      assert_equal expected, responses.key?(403)
    end

    assert_unverified.("/login", false, :login)
    assert_unverified.("/login", true, :login, :verify_account)
    assert_unverified.("/reset-password-request", false, :reset_password)
    assert_unverified.("/reset-password-request", true, :reset_password, :verify_account)
    assert_unverified.("/reset-password-request", false, :reset_password_verifies_account)
  end

  def test_webauthn_malformed_credential_data
    data = generate(:webauthn_login, :json, options: { json: true })

    ["/webauthn-auth", "/webauthn-login"].each do |path|
      assert_includes data[:paths][path][:post][:responses][422][:description], "missing or malformed credential data"
    end
  end

  def test_two_factor_single_link_redirect
    paths = generate(:otp)[:paths]

    assert_includes paths["/multifactor-manage"][:get][:responses][302][:description], "redirect to the only available setup or disable page"
    assert_includes paths["/multifactor-auth"][:get][:responses][302][:description], "redirect to the only available authentication page"
  end

  def test_second_factor_not_setup
    { sms_codes: ["/sms-setup", "/sms-confirm"], recovery_codes: ["/recovery-codes"] }.each do |feature, paths|
      primary, secondary = generate(feature), generate(feature, :otp)

      paths.product([:get, :post]).each do |path, verb|
        refute_includes primary[:paths][path][verb][:responses][302][:description], "2nd factor not setup"
        assert_includes secondary[:paths][path][verb][:responses][302][:description], "2nd factor not setup"
      end
    end
  end

  def test_change_password_concurrent_update
    responses = generate(:change_password, options: { password: false })[:paths]["/change-password"][:post][:responses]

    assert_equal "concurrent password update", responses[401][:description]
  end

  def test_account_expiration
    data = generate(:email_auth, :webauthn_login, :reset_password, :lockout, :account_expiration, :json, options: { json: true })

    %w[/login /email-auth /webauthn-login /reset-password-request /reset-password /unlock-account-request /unlock-account].each do |path|
      assert_includes data[:paths][path][:post][:responses][400][:description], "expired account"
    end
  end

  def test_password_expiration
    features = [:email_auth, :webauthn_login, :reset_password, :password_expiration, :json]

    data = generate(*features, options: { json: true })
    ["/login", "/email-auth"].each do |path|
      assert_equal "expired password", data[:paths][path][:post][:responses][400][:description]
    end
    refute_includes data[:paths]["/webauthn-login"][:post][:responses].keys, 400
    refute_includes data[:paths]["/change-password"][:post][:responses].keys, 400

    data = generate(*features, options: { json: true }) { webauthn_login_user_verification_additional_factor? true }
    assert_equal "expired password", data[:paths]["/webauthn-login"][:post][:responses][400][:description]

    data = generate(*features, options: { json: true }) { allow_password_change_after 3600 }
    ["/change-password", "/reset-password"].each do |path|
      assert_equal "password cannot be changed yet", data[:paths][path][:post][:responses][400][:description]
    end
  end

  def test_change_login_grace_period
    data = generate(:change_login, :verify_account_grace_period)

    assert_includes data[:paths]["/change-login"][:get][:responses][302][:description], "unverified account"
    assert_includes data[:paths]["/change-login"][:post][:responses][302][:description], "unverified account"
  end

  def test_webauthn_javascript
    data = generate(:webauthn_autofill)

    ["/webauthn-auth-js", "/webauthn-setup-js", "/webauthn-autofill-js"].each do |path|
      assert_equal ["text/javascript"], data[:paths][path][:get][:responses][200][:content].keys
    end
  end
end

class JSONTest < OpenAPITest
  def test_omits_get_routes
    data = generate(:login, :json, options: { json: true })

    assert_equal [:post], data[:paths]["/login"].keys
  end

  def test_enabled_for_json_only_configuration
    data = generate(:login, :json, json: :only) { only_json? true }

    assert_equal [:post], data[:paths]["/login"].keys
  end

  def test_requires_json_feature
    error = assert_raises(Rodauth::OpenAPI::Error) do
      generate(:login, options: { json: true })
    end

    assert_match "JSON feature is not enabled", error.message
  end

  def test_custom_error_statuses
    data = generate(:close_account, :json, options: { json: true }) do
      json_response_custom_error_status? true
    end

    assert_equal({
      200 => { description: "account successfully closed", content: json_content(:Success) },
      401 => { description: "invalid password, login required", content: json_content(:Error) },
    }, data[:paths]["/close-account"][:post][:responses])
  end

  def test_single_error_status
    data = generate(:close_account, :json, options: { json: true }) do
      json_response_custom_error_status? false
      json_response_error_status 418
    end

    assert_equal({
      200 => { description: "account successfully closed", content: json_content(:Success) },
      418 => { description: "invalid password, login required", content: json_content(:Error) },
    }, data[:paths]["/close-account"][:post][:responses])
  end

  def test_token_params
    {
      email_auth:          "/email-auth",
      lockout:             "/unlock-account",
      reset_password:      "/reset-password",
      verify_account:      "/verify-account",
      verify_login_change: "/verify-login-change",
    }.each do |feature, path|
      route = generate(feature)[:paths][path][:post]
      assert_nil find_param(route, "key")

      route = generate(feature) { allow_param_fallback_for_session_param? true }[:paths][path][:post]
      assert_equal false, find_param(route, "key")[:required]

      route = generate(feature, :json, options: { json: true })[:paths][path][:post]
      assert_equal true, find_param(route, "key")[:required]
    end
  end

  def test_json_response_schemas
    schemas = -> (*features, &config) { generate(*features, options: { json: true }, &config)[:components][:schemas] }

    schema = schemas.(:login, :json)[:Success]
    assert_equal ["success"], schema[:properties].keys
    assert_equal ["success"], schema[:required]

    schema = schemas.(:login, :json) { json_response_success_key nil }[:Success]
    assert_equal({ type: "object", properties: {} }, schema)

    schema = schemas.(:login, :jwt_refresh) { jwt_access_token_key "token" }[:Success]
    assert_equal ["success", "token"], schema[:properties].keys

    schema = schemas.(:login, :json) { json_response_error_key "message" }[:Error]
    assert_equal ["message", "field-error"], schema[:properties].keys
    assert_equal ["message"], schema[:required]
  end

  def test_json_response_content_type
    data = generate(:login, :json, options: { json: true }) { json_response_content_type "application/vnd.api+json" }

    assert_equal ["application/vnd.api+json"], data[:paths]["/login"][:post][:responses][200][:content].keys
  end

  def test_json_response_with_additional_data
    data = generate(:recovery_codes, :json, options: { json: true })

    assert_equal({
      allOf: [
        { "$ref": "#/components/schemas/Success" },
        {
          type: "object",
          properties: { codes: { type: "array", items: { type: "string" } } },
          required: [:codes],
        },
      ],
    }, data[:paths]["/recovery-codes"][:post][:responses][200][:content]["application/json"][:schema])
  end

  def test_components_are_json_only
    refute_includes generate(:login, :jwt_refresh).keys, :components
  end

  def test_jwt_security
    paths = generate(:login, :logout, :close_account, :webauthn_login, :jwt, options: { json: true })[:paths]

    assert_equal [{ JWT: [] }], paths["/close-account"][:post][:security]
    assert_equal [{}, { JWT: [] }], paths["/logout"][:post][:security]
    assert_equal [{}, { JWT: [] }], paths["/webauthn-login"][:post][:security]
    refute_includes paths["/login"][:post].keys, :security
    assert_equal "invalid JWT access token, expired JWT access token", paths["/close-account"][:post][:responses][400][:description]

    data = generate(:close_account, :json, options: { json: true })
    refute_includes data[:paths]["/close-account"][:post].keys, :security
    refute_includes data[:components].keys, :securitySchemes
  end

  def test_expired_jwt_status
    data = generate(:close_account, :jwt_refresh, options: { json: true }) { expired_jwt_access_token_status 419 }

    assert_equal "expired JWT access token", data[:paths]["/close-account"][:post][:responses][419][:description]
  end

  def test_jwt_refresh_is_json_only
    assert_empty generate(:jwt_refresh)[:paths]
  end

  def test_jwt_refresh_errors
    descriptions = -> (&config) do
      data = generate(:jwt_refresh, options: { json: true }, &config)
      data[:paths]["/jwt-refresh"][:post][:responses].slice(400, 401).transform_values { |response| response[:description] }
    end

    expected = { 400 => "invalid JWT access token, expired JWT access token, invalid JWT refresh token", 401 => "no JWT access token provided" }
    assert_equal expected, descriptions.()
    assert_equal expected, descriptions.() { json_response_custom_error_status? false }

    assert_equal "invalid JWT access token, invalid JWT refresh token", descriptions.() { allow_refresh_with_expired_jwt_access_token? true }[400]
  end

  def test_jwt_refresh_token_in_response
    tokens = -> (path, *features, **options, &config) do
      response = generate(*features, **options, &config)[:paths][path][:post][:responses][200]
      response[:content]["application/json"][:schema].fetch(:allOf, []).any? { |schema| schema[:required] == ["refresh_token"] }
    end
    json = { options: { json: true } }

    assert tokens.("/login", :login, :jwt_refresh, **json)
    assert tokens.("/email-auth", :email_auth, :jwt_refresh, **json)
    assert tokens.("/webauthn-login", :webauthn_login, :jwt_refresh, **json)
    assert tokens.("/create-account", :create_account, :jwt_refresh, **json)
    refute tokens.("/create-account", :verify_account, :jwt_refresh, **json)
    refute tokens.("/reset-password", :reset_password, :jwt_refresh, **json)
    assert tokens.("/reset-password", :reset_password, :jwt_refresh, **json) { reset_password_autologin? true }

    refute tokens.("/login", :login, :json, **json)
  end

  def test_request_body
    data = generate(:login, :logout, :json, options: { json: true })

    body = data[:paths]["/login"][:post][:requestBody]
    assert_equal ["application/json"], body[:content].keys
    assert_equal ["login", "password"], param_names(data[:paths]["/login"][:post])

    # content type is needed for Rodauth to recognize a JSON request
    body = data[:paths]["/logout"][:post][:requestBody]
    assert_equal({ content: { "application/json" => { schema: { type: "object", properties: {} } } }, required: true }, body)
  end

  def test_title
    assert_equal "Rodauth (JSON API)", generate(:login, :json, options: { json: true })[:info][:title]
  end

  # first request is made without credentials, in order to receive data for the second one
  def test_two_step_params_are_optional
    required = -> (path, *features, **options, &config) do
      route = generate(*features, **options, &config)[:paths][path][:post]
      param_names(route).select { |name| find_param(route, name)[:required] }
    end
    json = { options: { json: true } }

    assert_empty required.("/webauthn-setup", :webauthn, :json, **json)
    assert_empty required.("/webauthn-auth", :webauthn, :json, **json)
    assert_empty required.("/webauthn-remove", :webauthn, :json, **json)
    assert_equal ["login"], required.("/webauthn-login", :webauthn_login, :json, **json)
    assert_equal ["key"], required.("/verify-account", :webauthn_verify_account, :json, **json)
    assert_empty required.("/otp-setup", :otp, :json, **json)

    assert_equal ["otp_secret", "otp", "password"], required.("/otp-setup", :otp, :json, **json) { otp_keys_use_hmac? false }
    assert_equal ["webauthn_remove", "password"], required.("/webauthn-remove", :webauthn)
    assert_equal ["otp_secret", "otp_raw_secret", "otp", "password"], required.("/otp-setup", :otp)
  end

  def test_two_step_error_status
    descriptions = -> (**options, &config) do
      paths = generate(:webauthn_login, :otp, :json, options: { json: true, **options }, &config)[:paths]
      ["/webauthn-setup", "/webauthn-auth", "/webauthn-remove", "/webauthn-login", "/otp-setup"].to_h { |path| [path, paths[path][:post][:description]] }
    end

    descriptions.().each_value { |description| assert_includes description, "with 422 error status" }
    assert_includes descriptions.()["/webauthn-setup"], "(401 if password is missing as well)"
    refute_includes descriptions.(password: false)["/webauthn-setup"], "if password is missing"

    descriptions.() { json_response_custom_error_status? false }.each_value do |description|
      assert_includes description, "with 400 error status"
      refute_includes description, "if password is missing"
    end

    verify_account = generate(:webauthn_verify_account, :json, options: { json: true })[:paths]["/verify-account"][:post]
    assert_includes verify_account[:description], "with 422 error status"
  end

  private

  def json_content(name)
    { "application/json" => { schema: { "$ref": "#/components/schemas/#{name}" } } }
  end
end
