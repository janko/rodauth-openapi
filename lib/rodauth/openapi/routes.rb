module Rodauth
  class OpenAPI
    class Routes
      FEATURES = {}

      def self.define(name, tag, &definition)
        FEATURES[name] = -> do
          section tag, name
          instance_exec(&definition)
        end
      end

      attr_reader :data, :rodauth, :json

      def initialize(data, rodauth:, json:)
        @data = data
        @rodauth = rodauth
        @json = json
      end

      def section(tag, name)
        data[:tags] << {
          name: tag,
          externalDocs: {
            description: "Feature documentation",
            url: "http://rodauth.jeremyevans.net/rdoc/files/doc/#{name}_rdoc.html"
          }
        }
      end

      def get(...)
        route(:get, ...) unless json
      end

      def post(...)
        route(:post, ...)
      end

      def route(verb, name, summary, &)
        path = rodauth.send(:"#{name}_path")
        return if path.nil?

        tag = data[:tags].last[:name]

        data[:paths][path] ||= {}
        data[:paths][path][verb] = {
          tags: [tag],
          summary:,
          description: <<~MARKDOWN,
            ```ruby
            #{rodauth_invocation}.#{name}_route #=> "#{rodauth.send(:"#{name}_route")}"
            #{rodauth_invocation}.#{name}_path #=> "#{path}"
            #{rodauth_invocation}.#{name}_url #=> "https://example.com#{path}"

            #{rodauth_invocation}.current_route #=> :#{name} (in the request)
            ```
          MARKDOWN
          responses: {},
        }

        if verb == :post
          operation[:requestBody] = { content: { content_type => { schema: { type: "object", properties: {} } } } }
          # Rodauth recognizes JSON requests by content type, so the body needs to be sent even without params
          operation[:requestBody][:required] = true if json
        else
          operation[:parameters] = []
        end

        instance_exec(&)

        operation.delete(:requestBody) if verb == :post && !json && body_schema[:properties].empty?
      end

      def description(text)
        operation[:description] = [operation[:description], text].compact.join("\n")
      end

      def param(name, description, type:, example: nil, required: false, enum: nil)
        example ||= case type
        when :email then "user@example.com"
        when :password then "secret123"
        when :boolean then true
        when :token then "{account_id}#{rodauth.token_separator}{key_hmac}"
        end

        name = rodauth.send(:"#{name}_param")
        schema = { type: schema_type(type), enum: }.compact

        if operation[:requestBody]
          body_param(name, { **schema, description:, example: }.compact, required:)
        else
          operation[:parameters] << {
            name:,
            in: "query",
            description:,
            required:,
            style: "form",
            example:,
            schema:,
          }.compact
        end
      end

      def body_param(name, property, required:)
        body_schema[:properties][name] = property

        if required
          (body_schema[:required] ||= []) << name
          operation[:requestBody][:required] = true
        end
      end

      def body_schema
        operation[:requestBody][:content][content_type][:schema]
      end

      # Forms submit credential data as serialized JSON.
      def schema_type(type)
        case type
        when :boolean then "boolean"
        when :object  then json ? "object" : "string"
        else "string"
        end
      end

      def content_type
        json ? "application/json" : "application/x-www-form-urlencoded"
      end

      # Outside of JSON requests, Rodauth reads the token from the session by default.
      def session_token_param(name, description)
        return unless json || rodauth.send(:allow_param_fallback_for_session_param?)

        param name, description, type: :token, required: json
      end

      def html_response(description)
        response(200, description)
      end

      def javascript_response(description)
        response(200, description, content: { "text/javascript" => { schema: { type: "string" } } })
      end

      # Additional data is merged into the JSON response body.
      def success_response(description, data = {}, required: true)
        response(json ? 200 : 302, description)
        success_body(data, required:) if json
      end

      def error_response(name = nil, description)
        if json
          json_error_response(json_error_status(name), description)
        else
          response(rodauth.send(:"#{name}_error_status"), description)
        end
      end

      def json_error_response(status, description)
        response(status, description)
        error_body(status)
      end

      def redirect_error_response(name = nil, description)
        if json
          error_response(name, description)
        else
          response(302, description)
        end
      end

      def login_required_response
        jwt_security if json && feature?(:jwt)
        redirect_error_response :login_required, "login required"
      end

      # The user is still logged in, so that they can change their password.
      def expired_password_response
        redirect_error_response "expired password"
        error_body json_error_status, login_data if json
      end

      # Two-step JSON routes return data for the second request alongside an error.
      def first_step_response(text, data, password: false)
        status = json_error_status(:invalid_field)
        password_status = json_error_status(:invalid_password)
        password = false if password_status == status

        description <<~MARKDOWN
          If #{text} will be returned in the response with #{status} error status#{" (#{password_status} if password is missing as well)" if password}.
        MARKDOWN

        error_body status, data
        error_body password_status, data if password
      end

      # The challenge is stored in the session as well, even when the user isn't logged in.
      def webauthn_first_step(data, **options)
        first_step_response "credential data wasn't provided, credential options and challenge", data, **options
        description "The second request needs to include the session from the first response, as the challenge is tied to it."
        jwt_security optional: true if feature?(:jwt) && !operation[:security]
      end

      def json_error_status(name = nil)
        if name && rodauth.json_response_custom_error_status?
          rodauth.send(:"#{name}_error_status")
        else
          rodauth.json_response_error_status
        end
      end

      def response(status, description = "", **fields)
        responses = operation[:responses]
        if responses[status]
          responses[status][:description] = [responses[status][:description], description].join(", ")
        else
          responses[status] = { description: }
        end
        responses[status].merge!(fields)
      end

      def success_body(data = {}, required: true)
        component :schemas, :Success, success_schema
        json_body 200, :Success, data, required: (data.keys if required)
        jwt_header 200
      end

      def error_body(status, data = {})
        component :schemas, :Error, error_schema
        json_body status, :Error, data
        jwt_header status if data.any?
      end

      def jwt_header(status)
        return unless feature?(:jwt)

        component :headers, :JWT, { description: "JWT access token with updated session data", schema: { type: "string" } }
        operation[:responses][status][:headers] = { "Authorization" => { "$ref": "#/components/headers/JWT" } }
      end

      # Describes response body with the shared schema, extended with any additional data.
      def json_body(status, name, data, required: nil)
        response = operation[:responses][status]
        reference = { "$ref": "#/components/schemas/#{name}" }

        # different responses can share the same status
        existing = response.dig(:content, rodauth.json_response_content_type, :schema, :allOf, 1, :properties)
        data = { **existing, **data } if existing

        response[:content] = json_content(data.any? ? { allOf: [reference, object_schema(data, required:)] } : reference)
      end

      def json_content(schema)
        { rodauth.json_response_content_type => { schema: } }
      end

      def object_schema(properties, required: properties.keys)
        { type: "object", properties:, required: required&.any? ? required : nil }.compact
      end

      def success_schema
        properties = {}
        properties[rodauth.json_response_success_key] = { type: "string", description: "Success message" } if rodauth.json_response_success_key
        properties[rodauth.jwt_access_token_key] = { type: "string", description: "JWT access token" } if feature?(:jwt_refresh)

        object_schema(properties)
      end

      def error_schema
        object_schema({
          rodauth.json_response_error_key => { type: "string", description: "Error message" },
          rodauth.json_response_field_error_key => {
            type: "array",
            description: "Param name and error message, when the error is related to a specific param",
            items: { type: "string" },
            minItems: 2,
            maxItems: 2,
            example: [rodauth.login_param, "invalid login"],
          },
        }, required: [rodauth.json_response_error_key])
      end

      # Data included in JSON responses when the user gets logged in.
      def login_data(logged_in = true)
        return {} unless logged_in && feature?(:jwt_refresh)

        { rodauth.jwt_refresh_token_key => { type: "string", description: "JWT refresh token" } }
      end

      def webauthn_setup_data
        webauthn_data(:webauthn_setup, "Options for creating a credential, to be passed to navigator.credentials.create()")
      end

      def webauthn_auth_data
        webauthn_data(:webauthn_auth, "Options for retrieving a credential, to be passed to navigator.credentials.get()")
      end

      def webauthn_data(name, description)
        {
          rodauth.send(:"#{name}_param") => { type: "object", description: },
          rodauth.send(:"#{name}_challenge_param") => { type: "string", description: "Credential challenge" },
          rodauth.send(:"#{name}_challenge_hmac_param") => { type: "string", description: "Credential challenge HMAC" },
        }
      end

      # Rodauth verifies the token when it loads the session.
      def jwt_security(optional: false, allow_expired: false)
        component :securitySchemes, :JWT, { type: "http", scheme: "bearer", bearerFormat: "JWT" }
        operation[:security] = optional ? [{}, { JWT: [] }] : [{ JWT: [] }]

        # these statuses are used regardless of json_response_custom_error_status?
        json_error_response rodauth.json_response_error_status, "invalid JWT access token"
        expired_status = feature?(:jwt_refresh) ? rodauth.expired_jwt_access_token_status : rodauth.json_response_error_status
        json_error_response expired_status, "expired JWT access token" unless allow_expired
      end

      def component(type, name, definition)
        data[:components] ||= {}
        data[:components][type] ||= {}
        data[:components][type][name] ||= definition
      end

      # the operation currently being documented
      def operation
        data[:paths].values.last.values.last
      end

      def feature?(name)
        rodauth.features.include?(name)
      end

      def rodauth_invocation
        if rodauth.class.configuration_name
          "rodauth(:#{rodauth.class.configuration_name})"
        else
          "rodauth"
        end
      end
    end
  end
end
