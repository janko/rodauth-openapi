require "minitest/autorun"

require "roda"
require "sequel"
require "rodauth"
require "rodauth/openapi"

class OpenAPITest < Minitest::Test
  # Rodauth needs a database connection to configure itself, but generating
  # documentation doesn't execute any queries, so a mock is sufficient.
  DB = Sequel.mock

  # webauthn gem isn't available on JRuby
  def self.supported?(feature)
    RUBY_ENGINE != "jruby" || !feature.start_with?("webauthn")
  end

  private

  def auth_class(*features, name: nil, json: true, &block)
    skip "not supported on JRuby" unless features.all? { |feature| self.class.supported?(feature) }

    app = Class.new(Roda)
    app.plugin :json_parser, content_type_regexp: /\Aapplication\/json\b/i
    app.plugin :rodauth, name:, json: do
      db DB
      convert_token_id_to_integer? false
      domain "example.com"
      already_logged_in { }
      hmac_secret "secret"

      enable(*features)

      jwt_secret "secret" if features.include?(:jwt_refresh)
      instance_exec(&block) if block
    end
    app.rodauth(name)
  end

  def open_api(*features, options: {}, **config, &block)
    Rodauth::OpenAPI.new(auth_class(*features, **config, &block), **options)
  end

  def generate(*features, **config, &block)
    open_api(*features, **config, &block).generate
  end

  def param_names(route)
    params(route).keys
  end

  def find_param(route, name)
    params(route)[name]
  end

  # query parameters or request body properties by name
  def params(route)
    if route.key?(:parameters)
      route[:parameters].to_h { |param| [param[:name], param] }
    elsif route.key?(:requestBody)
      schema = route[:requestBody][:content].values.first[:schema]
      schema[:properties].to_h { |name, property| [name, { **property, required: schema.fetch(:required, []).include?(name) }] }
    else
      {}
    end
  end
end
