module Rodauth
  class OpenAPI
    Routes.define :webauthn_login, "WebAuthn Login" do
      post :webauthn_login, "Perform WebAuthn login" do
        jwt_tokens_description

        if json
          description <<~MARKDOWN
            In JSON mode, if credential data wasn't provided, input credential params will be returned in the response with #{first_step_status}:
            ```json
            {
              "#{rodauth.webauthn_auth_param}": { ... },
              "#{rodauth.webauthn_auth_challenge_param}": "...",
              "#{rodauth.webauthn_auth_challenge_hmac_param}": "..."
            }
            ```
          MARKDOWN
        end

        param :login, "Account email", type: :email, required: !feature?(:webauthn_autofill)
        param :webauthn_auth, "Credential data", type: :object, required: !json
        param :webauthn_auth_challenge, "Credential challenge", type: :string, required: !json
        param :webauthn_auth_challenge_hmac, "Credential challenge HMAC", type: :string, required: !json

        success_response "successfully logged in via WebAuthn"
        redirect_error_response :invalid_key, "invalid credential data"
        redirect_error_response :invalid_field, "missing or malformed credential data"
        redirect_error_response :invalid_field, "invalid credential sign count"
        redirect_error_response :invalid_field, "credential not found" if feature?(:webauthn_autofill)
        redirect_error_response :no_matching_login, "no matching login"
        redirect_error_response "expired account" if feature?(:account_expiration)
        # password expiration is only checked once the user is fully authenticated
        redirect_error_response "expired password" if feature?(:password_expiration) && rodauth.webauthn_login_user_verification_additional_factor?
      end
    end
  end
end
