# frozen_string_literal: true

module UltimateJsonRpc
  module Core
    class Request
      MAX_NESTING = 32

      attr_reader :method_name, :params, :id, :context

      # +context+ seeds the request context, typically with what the transport
      # knows about the caller. It is copied, so each request in a batch gets
      # its own Hash to write to.
      def initialize(data, context: nil)
        validate!(data)
        @method_name = data["method"].dup.freeze
        @params = deep_freeze(deep_dup(data["params"]))
        @id = data["id"].is_a?(String) ? data["id"].dup.freeze : data["id"]
        @context = context ? context.dup : {}
      end

      def notification?
        !@has_id
      end

      private

      def validate!(data)
        validate_structure!(data)
        validate_params!(data["params"]) if data.key?("params")
        @has_id = data.key?("id")
        validate_id!(data["id"]) if @has_id
      end

      def validate_structure!(data)
        raise InvalidRequest, "request must be a JSON object" unless data.is_a?(Hash)
        raise InvalidRequest, "jsonrpc must be \"2.0\"" unless data["jsonrpc"] == "2.0"

        valid_method = data["method"].is_a?(String) && !data["method"].empty?
        raise InvalidRequest, "method must be a non-empty String" unless valid_method
      end

      def validate_params!(params)
        return if params.is_a?(Array) || params.is_a?(Hash)

        raise InvalidRequest, "params must be an Array or Object"
      end

      def validate_id!(id)
        return if id.nil? || id.is_a?(String) || id.is_a?(Numeric)

        raise InvalidRequest, "id must be a String, Number, or Null"
      end

      def deep_dup(obj)
        case obj
        when Hash then obj.to_h { |k, v| [k.frozen? ? k : k.dup, deep_dup(v)] }
        when Array then obj.map { |v| deep_dup(v) }
        else obj.frozen? ? obj : obj.dup
        end
      end

      def deep_freeze(obj, depth = 0)
        raise InvalidRequest, "params nesting too deep (max #{MAX_NESTING})" if depth > MAX_NESTING

        case obj
        when Hash
          obj.each do |k, v|
            k.freeze
            deep_freeze(v, depth + 1)
          end
        when Array then obj.each { |v| deep_freeze(v, depth + 1) }
        end
        obj.freeze
      end
    end
  end
end
