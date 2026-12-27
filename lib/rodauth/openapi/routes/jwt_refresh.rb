module Rodauth
  class OpenAPI
    Routes.define :jwt_refresh, "JWT Refresh" do
      post :jwt_refresh, "Refresh JWT access token" do
        param :jwt_refresh_token_key, "JWT refresh token", type: :string, required: true

        jwt_security allow_expired: rodauth.allow_refresh_with_expired_jwt_access_token?

        response 200, "new JWT access and refresh tokens", content: json_content(object_schema({
          rodauth.jwt_access_token_key => { type: "string", description: "JWT access token" },
          **login_data,
        }))
        # this status is used regardless of json_response_custom_error_status?
        json_error_response rodauth.jwt_refresh_without_access_token_status, "no JWT access token provided"
        error_response "invalid JWT refresh token"
      end if json
    end
  end
end
