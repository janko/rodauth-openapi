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

      def route(verb, name, summary, &block)
        path = rodauth.send(:"#{name}_path")
        return if path.nil?

        tag = data[:tags].last[:name]

        data[:paths][path] ||= {}
        data[:paths][path][verb] = {
          tags: [tag],
          summary: summary,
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

        instance_exec(&block)

        operation.delete(:requestBody) if verb == :post && !json && body_schema[:properties].empty?
      end

      def description(text)
        operation[:description] = [operation[:description], text].compact.join("\n")
      end

      def jwt_tokens_description
        return unless json && feature?(:jwt_refresh)

        description <<~MARKDOWN
          After logging in, the response will include JWT access and refresh tokens:
          ```json
          {
            "#{rodauth.jwt_access_token_key}": "...",
            "#{rodauth.jwt_refresh_token_key}": "..."
          }
          ```
        MARKDOWN
      end

      def param(name, description, type:, example: nil, required: false, enum: nil)
        example ||= case type
        when :email then "user@example.com"
        when :password then "secret123"
        when :boolean then true
        when :token then "{account_id}#{rodauth.token_separator}{key_hmac}"
        end

        name = rodauth.send(:"#{name}_param")
        schema = { type: schema_type(type), enum: enum }.compact

        if operation[:requestBody]
          body_param(name, { **schema, description: description, example: example }.compact, required: required)
        else
          operation[:parameters] << {
            name: name,
            in: "query",
            description: description,
            required: required,
            style: "form",
            example: example,
            schema: schema,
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

      def json_response(description = "", example)
        response(200, description, content: { "application/json" => { schema: infer_schema(example), example: example } })
      end

      def infer_schema(example)
        case example
        when Hash  then { type: "object", properties: example.transform_values { |value| infer_schema(value) }, required: example.keys }
        when Array then { type: "array", items: infer_schema(example.first) }
        else { type: "string" }
        end
      end

      # Two-step JSON routes return data for the second request alongside an error.
      def first_step_status(password: false)
        status = json_error_status(:invalid_field)
        password_status = json_error_status(:invalid_password)

        if password && password_status != status
          "#{status} error status (#{password_status} if password is missing as well)"
        else
          "#{status} error status"
        end
      end

      def json_error_status(name)
        rodauth.json_response_custom_error_status? ? rodauth.send(:"#{name}_error_status") : rodauth.json_response_error_status
      end

      def success_response(description)
        status = json ? 200 : 302
        response(status, description)
      end

      def error_response(status = nil, description)
        status = rodauth.send(:"#{status}_error_status") if status.is_a?(Symbol)
        if json && (status.nil? || !rodauth.json_response_custom_error_status?)
          status = rodauth.json_response_error_status
        end
        response(status, description)
      end

      def redirect_error_response(name = nil, description)
        status = if json
          if rodauth.json_response_custom_error_status? && name
            rodauth.send(:"#{name}_error_status")
          else
            rodauth.json_response_error_status
          end
        else
          302
        end
        response(status, description)
      end

      def response(status, description = "", **fields)
        responses = operation[:responses]
        if responses[status]
          responses[status][:description] = [responses[status][:description], description].join(", ")
        else
          responses[status] = { description: description }
        end
        responses[status].merge!(fields)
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
