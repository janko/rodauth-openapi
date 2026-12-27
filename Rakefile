# frozen_string_literal: true

require "bundler/gem_tasks"
require "rake/testtask"

Rake::TestTask.new do |t|
  t.libs << "test"
  t.test_files = FileList["test/**/*_test.rb"]
  t.warning = true
end

desc "Preview documentation with all features enabled in Redoc (mode is json or html)"
task :preview, [:mode] do |_, args|
  mode = args.fetch(:mode, "json")
  abort "Unknown mode: #{mode} (expected json or html)" unless ["json", "html"].include?(mode)

  $LOAD_PATH.unshift File.expand_path("lib", __dir__)

  require "roda"
  require "sequel"
  require "rodauth"
  require "rodauth/openapi"
  require "tmpdir"

  features = FileList["lib/rodauth/openapi/routes/*.rb"].pathmap("%n").map(&:to_sym)
  features.reject! { |feature| feature.start_with?("webauthn") } if RUBY_ENGINE == "jruby"
  # these don't have their own routes, but they add params and responses to others
  features += [:account_expiration, :active_sessions, :password_expiration]

  app = Class.new(Roda)
  app.plugin :json_parser, content_type_regexp: /\Aapplication\/json\b/i
  app.plugin :rodauth, json: true do
    db Sequel.mock
    enable(*features)
    convert_token_id_to_integer? false
    already_logged_in { }
    domain "example.com"
    hmac_secret "secret"
    jwt_secret "secret"
  end

  spec = Rodauth::OpenAPI.new(app.rodauth, json: mode == "json").to_json
  path = File.join(Dir.tmpdir, "rodauth-openapi-#{mode}.html")

  File.write(path, <<~HTML)
    <!DOCTYPE html>
    <html>
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Rodauth OpenAPI preview</title>
        <style>body { margin: 0 }</style>
      </head>
      <body>
        <div id="redoc"></div>
        <script type="module">
          import { init } from "https://cdn.redoc.ly/redoc/v3.4.2/bundles/redoc.standalone.js"

          init(#{spec.gsub("</", "<\\/")}, {
            disableTelemetry: true,
            schemasExpansionLevel: "all",
            schemaDefinitionsTagName: "Schemas",
          }, document.getElementById("redoc"))
        </script>
      </body>
    </html>
  HTML

  puts path
  system RbConfig::CONFIG["host_os"].include?("darwin") ? "open" : "xdg-open", path
end

task default: :test
