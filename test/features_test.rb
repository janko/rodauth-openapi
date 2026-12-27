require "test_helper"
require "json_schemer"

class FeaturesTest < OpenAPITest
  # paths added by each feature, without those added by its dependencies
  PATHS = {
    change_login:        %w[/change-login],
    change_password:     %w[/change-password],
    close_account:       %w[/close-account],
    confirm_password:    %w[/confirm-password],
    create_account:      %w[/create-account],
    email_auth:          %w[/email-auth-request /email-auth],
    jwt_refresh:         %w[/jwt-refresh],
    lockout:             %w[/unlock-account-request /unlock-account],
    login:               %w[/login],
    logout:              %w[/logout],
    otp:                 %w[/otp-auth /otp-setup /otp-disable],
    otp_unlock:          %w[/otp-unlock],
    recovery_codes:      %w[/recovery-auth /recovery-codes],
    remember:            %w[/remember],
    reset_password:      %w[/reset-password-request /reset-password],
    sms_codes:           %w[/sms-request /sms-auth /sms-setup /sms-confirm /sms-disable],
    two_factor_base:     %w[/multifactor-manage /multifactor-auth /multifactor-disable],
    verify_account:      %w[/verify-account /verify-account-resend],
    verify_login_change: %w[/verify-login-change],
    webauthn:            %w[/webauthn-auth-js /webauthn-auth /webauthn-setup-js /webauthn-setup /webauthn-remove],
    webauthn_autofill:   %w[/webauthn-autofill-js],
    webauthn_login:      %w[/webauthn-login],
  }

  MODES = {
    html:             {},
    json:             { json: true },
    without_password: { password: false },
  }

  # paths expected for each feature in the given mode
  def self.paths(mode)
    PATHS.to_h do |feature, paths|
      paths = [] if feature == :jwt_refresh && mode != :json
      paths = paths.grep_v(/-js\z/) if mode == :json
      [feature, paths]
    end.select { |feature, paths| supported?(feature) && paths.any? }
  end

  # Routes are loaded by feature name, and missing files are ignored, so a
  # misnamed file would silently omit the feature from documentation.
  def test_route_files_match_features
    files = Dir[File.expand_path("../lib/rodauth/openapi/routes/*.rb", __dir__)]

    assert_equal PATHS.keys.sort, files.map { |file| File.basename(file, ".rb").to_sym }.sort
  end

  MODES.each do |mode, options|
    paths(mode).each do |feature, paths|
      define_method(:"test_#{feature}_#{mode}") do
        data = generate(feature, :json, options:)

        assert_empty paths - data[:paths].keys
        assert_valid_document data
      end
    end
  end

  MODES.each do |mode, options|
    define_method(:"test_all_features_#{mode}") do
      features = PATHS.keys.select { |feature| self.class.supported?(feature) }
      data = generate(*features, :json, options:)
      expected = self.class.paths(mode)

      assert_equal expected.values.flatten.sort, data[:paths].keys.sort
      assert_equal expected.size, data[:tags].size
      assert_valid_document data
    end
  end

  private

  def assert_valid_document(data)
    document = JSONSchemer.openapi(JSON.parse(JSON.generate(data)))
    errors = document.validate.map { |error| error["error"] }

    assert_empty errors
  end
end
