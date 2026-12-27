module Rodauth
  class OpenAPI
    Routes.define :webauthn, "WebAuthn" do
      get :webauthn_auth_js, "Get WebAuthn authentication JavaScript" do
        javascript_response "JavaScript for WebAuthn authentication form"
      end

      get :webauthn_auth, "View WebAuthn authentication page" do
        html_response "WebAuthn authentication form"
        login_required_response
        redirect_error_response :two_factor_already_authenticated, "already authenticated via WebAuthn"
        redirect_error_response :webauthn_not_setup, "WebAuthn not setup"
      end

      post :webauthn_auth, "Perform WebAuthn authentication" do
        param :webauthn_auth, "Credential data", type: :object, required: !json
        param :webauthn_auth_challenge, "Credential challenge", type: :string, required: !json
        param :webauthn_auth_challenge_hmac, "Credential challenge HMAC", type: :string, required: !json

        success_response "successfully authenticated via WebAuthn"
        error_response :invalid_key, "invalid credential data"
        error_response :invalid_field, "missing or malformed credential data"
        error_response :invalid_field, "invalid credential sign count"
        login_required_response
        redirect_error_response :two_factor_already_authenticated, "already authenticated via WebAuthn"
        redirect_error_response :webauthn_not_setup, "WebAuthn not setup"

        webauthn_first_step webauthn_auth_data if json
      end

      get :webauthn_setup_js, "Get WebAuthn setup JavaScript" do
        javascript_response "JavaScript for WebAuthn setup form"
      end

      get :webauthn_setup, "View WebAuthn setup page" do
        html_response "WebAuthn setup form"
        login_required_response
        redirect_error_response :two_factor_need_authentication, "2nd factor required"
      end

      post :webauthn_setup, "Perform WebAuthn setup" do
        param :webauthn_setup, "Credential data", type: :object, required: !json
        param :webauthn_setup_challenge, "Credential challenge", type: :string, required: !json
        param :webauthn_setup_challenge_hmac, "Credential challenge HMAC", type: :string, required: !json
        param :password, "Current account password", type: :password, required: !json if rodauth.two_factor_modifications_require_password?

        success_response "WebAuthn successfully setup"
        error_response :invalid_field, "invalid credential data"
        error_response :invalid_field, "duplicate credential ID"
        error_response :invalid_password, "invalid password" if rodauth.two_factor_modifications_require_password?
        login_required_response
        redirect_error_response :two_factor_need_authentication, "2nd factor required"

        webauthn_first_step webauthn_setup_data, password: rodauth.two_factor_modifications_require_password? if json
      end

      get :webauthn_remove, "View WebAuthn authenticator removal page" do
        html_response "WebAuthn authenticator removal form"
        login_required_response
        redirect_error_response :two_factor_need_authentication, "2nd factor required"
        redirect_error_response :webauthn_not_setup, "WebAuthn not setup"
      end

      post :webauthn_remove, "Remove WebAuthn authenticator" do
        param :webauthn_remove, "Credential ID", type: :string, required: !json
        param :password, "Current account password", type: :password, required: !json if rodauth.two_factor_modifications_require_password?

        success_response "WebAuthn authenticator successfully removed"
        error_response :invalid_field, "invalid credential ID"
        error_response :invalid_password, "invalid password" if rodauth.two_factor_modifications_require_password?
        login_required_response
        redirect_error_response :two_factor_need_authentication, "2nd factor required"
        redirect_error_response :webauthn_not_setup, "WebAuthn not setup"

        if json
          first_step_response "credential ID wasn't provided, last usage of every credential", {
            rodauth.webauthn_remove_param => {
              type: "object",
              description: "Time of last use by credential ID",
              additionalProperties: { type: "string" },
              example: { "abc123" => "2024-10-10 00:37:10 UTC" },
            },
          }
        end
      end
    end
  end
end
