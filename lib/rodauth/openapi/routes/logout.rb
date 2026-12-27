module Rodauth
  class OpenAPI
    Routes.define :logout, "Logout" do
      get :logout, "View logout page" do
        html_response "logout form"
      end

      post :logout, "Perform logout" do
        param :global_logout, "Logs out all active sessions when present, regardless of the value", type: :boolean, enum: [true] if feature?(:active_sessions)
        param :jwt_refresh_token_key, "JWT refresh token to delete (\"all\" deletes all tokens)", type: :string if feature?(:jwt_refresh)

        success_response "successful logout"
        jwt_security optional: true if json && feature?(:jwt)
      end
    end
  end
end
