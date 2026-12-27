source "https://rubygems.org"

gemspec

gem "rake", "~> 13.0"

group :test do
  gem "minitest"

  # needed by Rodauth features
  gem "bcrypt"
  gem "jwt"
  gem "mail"
  gem "rotp"
  gem "rqrcode"
  gem "tilt"
  gem "webauthn", platforms: :mri # depends on a C extension

  gem "json_schemer", "~> 2.0"

  # needed by the Rails generator
  gem "rodauth-rails", "~> 2.0"
end
