module Rodauth
  class OpenAPI
    Routes.define :otp, "OTP" do
      get :otp_auth, "View TOTP authentication page" do
        html_response "TOTP authentication form"
        login_required_response
        redirect_error_response :two_factor_already_authenticated, "already authenticated via TOTP"
        redirect_error_response :two_factor_not_setup, "TOTP not setup"
        redirect_error_response :lockout, "TOTP locked out"
      end

      post :otp_auth, "Perform TOTP authentication" do
        param :otp_auth, "TOTP code", type: :string, required: true

        success_response "successfully authenticated via TOTP"
        error_response :invalid_key, "invalid TOTP code"
        login_required_response
        redirect_error_response :two_factor_already_authenticated, "already authenticated via TOTP"
        redirect_error_response :two_factor_not_setup, "TOTP not setup"
        redirect_error_response :lockout, "TOTP locked out"
      end

      get :otp_setup, "View TOTP setup page" do
        html_response "TOTP setup form"
        login_required_response
        redirect_error_response :two_factor_need_authentication, "2nd factor required"
        redirect_error_response "TOTP already setup"
      end

      post :otp_setup, "Perform TOTP setup" do
        two_step = json && rodauth.otp_keys_use_hmac?

        param :otp_setup, "TOTP secret", type: :string, required: !two_step
        param :otp_setup_raw, "TOTP raw secret", type: :string, required: !two_step if rodauth.otp_keys_use_hmac?
        param :otp_auth, "TOTP code", type: :string, required: !two_step
        param :password, "Current account password", type: :password, required: !two_step if rodauth.two_factor_modifications_require_password?

        success_response "TOTP successfully setup"
        error_response :invalid_field, "invalid TOTP secret"
        error_response :invalid_password, "invalid password" if rodauth.two_factor_modifications_require_password?
        error_response :invalid_key, "Invalid TOTP code"
        login_required_response
        redirect_error_response :two_factor_need_authentication, "2nd factor required"
        redirect_error_response "TOTP already setup"

        if two_step
          first_step_response "TOTP secret wasn't provided, a valid TOTP secret for the second request", {
            rodauth.otp_setup_param => { type: "string", description: "TOTP secret" },
            rodauth.otp_setup_raw_param => { type: "string", description: "TOTP raw secret" },
          }
        end
      end

      get :otp_disable, "View TOTP disable page" do
        html_response "TOTP disable form"
        login_required_response
        redirect_error_response :two_factor_need_authentication, "2nd factor required"
        redirect_error_response :two_factor_not_setup, "TOTP not setup"
      end

      post :otp_disable, "Perform TOTP disable" do
        param :password, "Current account password", type: :password, required: true if rodauth.two_factor_modifications_require_password?

        success_response "TOTP successfully disabled"
        error_response :invalid_password, "invalid password" if rodauth.two_factor_modifications_require_password?
        login_required_response
        redirect_error_response :two_factor_need_authentication, "2nd factor required"
        redirect_error_response :two_factor_not_setup, "TOTP not setup"
      end
    end
  end
end
