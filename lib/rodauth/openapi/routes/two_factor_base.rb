module Rodauth
  class OpenAPI
    Routes.define :two_factor_base, "Two Factor Base" do
      links = { type: "array", items: { type: "string", description: "Path" } }

      route (json ? :post : :get), :two_factor_manage, "View two factor management page" do
        if json
          success_response "available setup and disable links", { setup_links: links, remove_links: links }
        else
          html_response "two factor management page"
          response 302, "redirect to the only available setup or disable page"
        end
        login_required_response
        redirect_error_response :two_factor_need_authentication, "2nd factor required"
      end

      route (json ? :post : :get), :two_factor_auth, "View two factor authentication page" do
        if json
          success_response "available authentication links", { auth_links: links }
        else
          html_response "two factor authentication page"
          response 302, "redirect to the only available authentication page"
        end
        login_required_response
        redirect_error_response :two_factor_not_setup, "2nd factor not setup"
        redirect_error_response :two_factor_already_authenticated, "2nd factor already authenticated"
      end

      get :two_factor_disable, "View two factor disable page" do
        html_response "two factor disable page"
        redirect_error_response :two_factor_not_setup, "2nd factor not setup"
        login_required_response
        redirect_error_response :two_factor_need_authentication, "2nd factor required"
      end

      post :two_factor_disable, "Disable two factor authentication" do
        param :password, "Current account password", type: :password, required: true if rodauth.two_factor_modifications_require_password?

        success_response "2nd factor successfully disabled"
        error_response :invalid_password, "invalid password" if rodauth.two_factor_modifications_require_password?
        redirect_error_response :two_factor_not_setup, "2nd factor not setup"
        login_required_response
        redirect_error_response :two_factor_need_authentication, "2nd factor required"
      end
    end
  end
end
