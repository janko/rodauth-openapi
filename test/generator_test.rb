require "test_helper"
require "tmpdir"
require "rails"
require "action_controller/railtie"
require "rodauth/rails"
require "generators/rodauth/openapi_generator"

class GeneratorTest < Minitest::Test
  class RodauthApp < Rodauth::Rails::App
    configuration = -> (*) do
      db OpenAPITest::DB
      convert_token_id_to_integer? false
      already_logged_in { }
      enable :login, :close_account
    end

    configure(&configuration)
    configure(:admin) do
      instance_exec(&configuration)
      enable :json
      prefix "/admin"
    end
  end

  Rodauth::Rails.configure { |config| config.app = "GeneratorTest::RodauthApp" }

  def test_lookup
    assert_equal Rodauth::Generators::OpenAPIGenerator, Rails::Generators.find_by_namespace("rodauth:openapi")
  end

  def test_default_options
    data = YAML.load(run_generator)

    assert_equal "Rodauth (HTML)", data["info"]["title"]
    assert_equal ["/close-account", "/login"], data["paths"].keys.sort
  end

  def test_format
    data = JSON.parse(run_generator("--format", "json"))

    assert_equal ["/close-account", "/login"], data["paths"].keys.sort
  end

  def test_name
    data = YAML.load(run_generator("--name", "admin"))

    assert_equal ["/admin/close-account", "/admin/login"], data["paths"].keys.sort
  end

  def test_json
    data = YAML.load(run_generator("--name", "admin", "--json"))

    assert_equal "Rodauth (JSON API)", data["info"]["title"]
    assert_equal ["post"], data["paths"]["/admin/login"].keys
  end

  def test_json_feature_not_enabled
    assert_match "JSON feature is not enabled", run_generator("--json")
  end

  def test_no_password
    close_account = -> (*args) { YAML.load(run_generator(*args))["paths"]["/close-account"]["post"] }

    assert_includes close_account.().keys, "requestBody"
    refute_includes close_account.("--no-password").keys, "requestBody"
  end

  def test_save
    Dir.mktmpdir do |dir|
      path = File.join(dir, "openapi.yml")

      assert_empty run_generator("--save", path)
      assert_equal run_generator, File.read(path)
    end
  end

  private

  def run_generator(*args)
    capture_io { Rodauth::Generators::OpenAPIGenerator.start(args) }.first
  end
end
