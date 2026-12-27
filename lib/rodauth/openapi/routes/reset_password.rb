module Rodauth
  class OpenAPI
    Routes.define :reset_password, "Reset Password" do
      get :reset_password_request, "View password reset request page" do
        html_response "password reset request form"
      end

      post :reset_password_request, "Perform password reset request" do
        param :login, "Email address for the account", type: :email, required: true

        success_response "successfully sent reset password email"
        error_response :no_matching_login, "no matching login"
        error_response :unopen_account, "unverified account" unless rodauth.skip_status_checks? || feature?(:reset_password_verifies_account)
        redirect_error_response "email recently sent"
        redirect_error_response "expired account" if feature?(:account_expiration)
      end

      get :reset_password, "View password reset page" do
        param :reset_password_key, "Password reset token", type: :token, required: true

        response 302, "token stored in session"
        html_response "password reset form"
        redirect_error_response "invalid or expired password reset key"
        redirect_error_response "password cannot be changed yet" if feature?(:password_expiration) && rodauth.allow_password_change_after > 0
      end

      post :reset_password, "Perform password reset" do
        jwt_tokens_description if rodauth.reset_password_autologin?

        session_token_param :reset_password_key, "Password reset token"
        param :password, "Password to set", type: :password, required: true
        param :password_confirm, "Password confirmation", type: :password, required: true if rodauth.require_password_confirmation?

        success_response "successfully reset password"
        redirect_error_response :invalid_key, "invalid or expired password reset key"
        error_response :invalid_field, "invalid password"
        error_response :invalid_field, "same as existing password"
        error_response :unmatched_field, "passwords do not match" if rodauth.require_password_confirmation?
        redirect_error_response "password cannot be changed yet" if feature?(:password_expiration) && rodauth.allow_password_change_after > 0
        redirect_error_response "expired account" if feature?(:account_expiration)
      end
    end
  end
end
