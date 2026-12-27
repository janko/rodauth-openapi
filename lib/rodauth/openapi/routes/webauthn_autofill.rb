module Rodauth
  class OpenAPI
    Routes.define :webauthn_autofill, "WebAuthn Autofill" do
      get :webauthn_autofill_js, "Get WebAuthn autofill JavaScript" do
        javascript_response "JavaScript for autofilling WebAuthn credentials on login"
      end
    end
  end
end
