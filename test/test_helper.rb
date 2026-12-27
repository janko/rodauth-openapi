require "minitest/autorun"

require "roda"
require "sequel"
require "rodauth"
require "rodauth/openapi"

class OpenAPITest < Minitest::Test
  # Rodauth needs a database connection to configure itself, but generating
  # documentation doesn't execute any queries, so a mock is sufficient.
  DB = Sequel.mock

  private

  def auth_class(*features, name: nil, json: true, &block)
    app = Class.new(Roda)
    app.plugin :json_parser, content_type_regexp: /\Aapplication\/json\b/i
    app.plugin :rodauth, name: name, json: json do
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
    route[:parameters].map { |param| param[:name] }
  end

  def find_param(route, name)
    route[:parameters].find { |param| param[:name] == name }
  end
end
