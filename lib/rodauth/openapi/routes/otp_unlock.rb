module Rodauth
  class OpenAPI
    Routes.define :otp_unlock, "OTP Unlock" do
      get :otp_unlock, "View TOTP unlock page" do
        html_response "TOTP unlock form"
        redirect_error_response :otp_unlock_not_locked_out, "TOTP not locked out"
        login_required_response
        redirect_error_response :two_factor_not_setup, "TOTP not setup"
      end

      post :otp_unlock, "Perform TOTP unlock step" do
        progress = {
          num_successes: { type: "integer", description: "Number of successful authentications so far" },
          required_successes: { type: "integer", description: "Number of successful authentications needed to unlock TOTP" },
          next_attempt_after: { type: "integer", description: "Timestamp after which the next code can be submitted" },
        }
        deadline = { type: "integer", description: "Timestamp until which the next code needs to be submitted" }

        param :otp_auth, "TOTP code", type: :string, required: true

        success_response "TOTP authentication successful, TOTP successfully unlocked", { **progress, deadline: }, required: false
        redirect_error_response :otp_unlock_auth_failure, "TOTP code invalid"
        redirect_error_response :otp_unlock_auth_deadline_passed, "TOTP unlock deadline passed"
        redirect_error_response :otp_unlock_auth_not_yet_available, "TOTP unlock not yet available"
        redirect_error_response :otp_unlock_not_locked_out, "TOTP not locked out"
        login_required_response
        redirect_error_response :two_factor_not_setup, "TOTP not setup"

        if json
          error_body json_error_status(:otp_unlock_auth_failure), progress
          error_body json_error_status(:otp_unlock_auth_not_yet_available), progress
        end
      end
    end
  end
end
