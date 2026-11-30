# frozen_string_literal: true

module UltimateJsonRpc
  module Core
    # @api private
    VARIADIC_DEFAULTS = { rest: "args", keyrest: "kwargs" }.freeze
    private_constant :VARIADIC_DEFAULTS

    # Methods Ruby itself provides that must never become remotely callable.
    # Only Ruby's own implementations are refused: a method the application
    # defines under one of these names (Files.open, Jobs.spawn) is exposed like
    # any other, as is any name passed to expose_method or used as a namespace.
    DANGEROUS_METHODS = %w[
      eval instance_eval class_eval module_eval
      send public_send __send__
      system exec spawn fork
      define_method remove_method undef_method
      binding method_missing respond_to_missing?
      exit exit! abort
      require require_relative load
      open
      instance_variable_get instance_variable_set
      class_variable_get class_variable_set
      const_get const_set remove_const
      method
      include extend prepend
      attr_accessor attr_reader attr_writer
      public private protected
    ].freeze
    private_constant :DANGEROUS_METHODS

    TYPE_CHECKS = {
      "string" => String, "number" => Numeric, "integer" => Integer,
      "boolean" => [TrueClass, FalseClass], "array" => Array,
      "object" => Hash, "null" => NilClass
    }.freeze
    private_constant :TYPE_CHECKS

    JSON_TYPE_NAMES = {
      String => "string", Integer => "integer", Float => "number",
      TrueClass => "boolean", FalseClass => "boolean",
      Array => "array", Hash => "object", NilClass => "null"
    }.freeze
    private_constant :JSON_TYPE_NAMES

    PARAM_FLAGS = {
      req: { "required" => true }, keyreq: { "required" => true, "keyword" => true },
      opt: {}, key: { "keyword" => true },
      rest: { "variadic" => true }, keyrest: { "variadic" => true, "keyword" => true }
    }.freeze
    private_constant :PARAM_FLAGS

    module ParamValidator
      private

      def validate_params!(callable, params, schema)
        return unless schema

        case params
        when Array then validate_positional!(callable, params, schema)
        when Hash then validate_keyword!(params, schema)
        end
      end

      def validate_positional!(callable, params, schema)
        names = callable.parameters.filter_map { |type, pname| pname&.to_s unless type == :block }
        params.each_with_index do |value, index|
          validate_value!(names[index], value, schema[names[index]]) if names[index] && schema[names[index]]
        end
      end

      def validate_keyword!(params, schema)
        params.each { |k, v| validate_value!(k.to_s, v, schema[k.to_s]) if schema.key?(k.to_s) }
      end

      def validate_value!(name, value, pschema)
        check_param_type!(name, value, pschema)
        check_param_enum!(name, value, pschema)
      end

      def check_param_type!(name, value, pschema)
        type = pschema["type"]
        return unless type

        expected = TYPE_CHECKS[type]
        return unless expected
        return unless Array(expected).none? { |k| value.is_a?(k) }

        raise InvalidParams, "parameter '#{name}' must be #{type}, " \
                             "got #{JSON_TYPE_NAMES.fetch(value.class, value.class.name)}"
      end

      def check_param_enum!(name, value, pschema)
        return unless (enum = pschema["enum"]) && !enum.include?(value)

        raise InvalidParams, "parameter '#{name}' must be one of: #{enum.map(&:inspect).join(", ")}"
      end
    end
    private_constant :ParamValidator

    # Checks params against the callable's signature before it is called. Doing
    # this up front, instead of rescuing ArgumentError around the call, means an
    # ArgumentError raised inside the method body is never reported to the
    # client as Invalid params.
    module SignatureValidator
      # What a callable accepts, worked out once when it is registered.
      # +max_args+ is nil when there is no upper limit on positional arguments.
      Signature = Data.define(:min_args, :max_args, :keywords, :required_keywords, :keyrest)
      NO_PARAMS = {}.freeze
      private_constant :Signature, :NO_PARAMS

      private

      def build_signature(callable)
        names = signature_source(callable).parameters.group_by(&:first)
                                          .transform_values { |list| list.map { |_, name| name.to_s } }
        min_args, max_args = positional_range(callable, names)
        Signature.new(
          min_args:, max_args:, keyrest: names.key?(:keyrest),
          keywords: names.values_at(:key, :keyreq).compact.flatten.freeze,
          required_keywords: names.fetch(:keyreq, []).freeze
        )
      end

      # A block (non-lambda Proc) ignores extra positional arguments and fills
      # missing ones with nil, so any number of them is acceptable.
      def positional_range(callable, names)
        return [0, nil] if callable.is_a?(Proc) && !callable.lambda?

        required = names.fetch(:req, []).size
        [required, names.key?(:rest) ? nil : required + names.fetch(:opt, []).size]
      end

      # A callable object that is neither a Proc nor a Method describes its
      # signature through its #call method.
      def signature_source(callable) = callable.respond_to?(:parameters) ? callable : callable.method(:call)

      def validate_signature!(signature, params)
        case params
        when Hash then check_keywords!(signature, params)
        when Array, nil then check_keywords!(signature, NO_PARAMS)
        else return
        end
        check_arity!(signature, params.is_a?(Array) ? params.size : 0)
      end

      def check_keywords!(signature, params)
        reject_unknown_keywords!(signature, params) unless signature.keyrest
        return if signature.required_keywords.empty?

        missing = signature.required_keywords.reject { |name| params.key?(name) || params.key?(name.to_sym) }
        return if missing.empty?

        raise InvalidParams, "missing keyword#{"s" if missing.size > 1}: #{missing.map { |k| ":#{k}" }.join(", ")}"
      end

      def reject_unknown_keywords!(signature, params)
        unknown = params.each_key.find { |key| !signature.keywords.include?(key.to_s) }
        raise InvalidParams, "unknown keyword: #{unknown}" if unknown
      end

      def check_arity!(signature, given)
        min = signature.min_args
        max = signature.max_args
        return if given >= min && (max.nil? || given <= max)

        expected = if max.nil? then "#{min}+"
                   elsif max == min then min.to_s
                   else "#{min}..#{max}"
                   end
        raise InvalidParams, "wrong number of arguments (given #{given}, expected #{expected})"
      end

      # A natively implemented callable (Math.method(:sqrt), :upcase.to_proc)
      # may report its signature as "anything goes" and do its own arity check.
      def native?(callable) = callable.respond_to?(:source_location) && callable.source_location.nil?
    end
    private_constant :SignatureValidator

    class Handler
      include ParamValidator
      include SignatureValidator

      Entry = Struct.new(:callable, :signature, :description, :returns, :deprecated, :params_schema)
      private_constant :Entry

      def initialize
        @entries = {}
      end

      def expose(target, namespace: nil, only: nil, except: nil, descriptions: nil, returns: nil, deprecated: nil,
                 params_schema: nil)
        validate_expose_args!(target, only, except)
        prefix = namespace.to_s.then { |ns| ns.empty? ? "" : "#{ns}." }
        callables = only ? named_callables(target, only) : discovered_callables(target, except)
        Kernel.warn "UltimateJsonRpc: expose registered 0 methods from #{target.inspect}" if callables.empty?
        callables.each do |method_name, callable|
          register_exposed(prefix:, method_name:, callable:, descriptions:, returns:, deprecated:, params_schema:)
        end
      end

      def expose_method(name, callable = nil, description: nil, returns: nil, deprecated: nil, params_schema: nil,
                        &block)
        callable = resolve_callable(callable, block)
        name = name.to_s
        validate_method_name!(name)
        @entries[name] = Entry.new(
          callable: callable,
          signature: build_signature(callable),
          description: description&.to_s,
          returns: returns,
          deprecated: normalize_deprecated(deprecated),
          params_schema: params_schema&.transform_keys(&:to_s)
        )
      end

      def call(method_name, params)
        entry = @entries[method_name]
        raise MethodNotFound, method_name unless entry

        validate_signature!(entry.signature, params)
        validate_params!(entry.callable, params, entry.params_schema)
        invoke_callable(entry.callable, params)
      end

      def method?(method_name) = @entries.key?(method_name)
      def methods_list = @entries.keys.sort
      def methods_info = @entries.keys.sort.map { |name| method_info(name) }
      def size = @entries.size
      def empty? = @entries.empty?

      def freeze
        @entries.each_value(&:freeze)
        @entries.freeze
        super
      end

      private

      def method_info(name)
        entry = @entries[name]
        info = { "name" => name }
        add_method_metadata(info:, entry:)
        info
      end

      def add_method_metadata(info:, entry:)
        info["description"] = entry.description if entry.description
        add_params(info:, entry:)
        info["result"] = build_result(entry.returns) if entry.returns
        info["deprecated"] = entry.deprecated if entry.deprecated
      end

      def add_params(info:, entry:)
        schema = entry.params_schema
        params = entry.callable.parameters.filter_map { |type, pname| param_descriptor(type:, pname:, schema:) }
        info["params"] = params unless params.empty?
      end

      def build_result(returns)
        case returns
        when Hash then { "name" => "result" }.merge(returns)
        when String then { "name" => "result", "schema" => { "type" => returns } }
        else { "name" => "result", "schema" => returns }
        end
      end

      def param_descriptor(type:, pname:, schema:)
        return if type == :block

        name = pname&.to_s || VARIADIC_DEFAULTS.fetch(type, "arg")
        desc = { "name" => name }.merge(PARAM_FLAGS.fetch(type, {}))
        desc["schema"] = schema[name] if schema&.key?(name)
        desc
      end

      def register_exposed(prefix:, method_name:, callable:, descriptions:, returns:, deprecated:, params_schema:)
        full_name = "#{prefix}#{method_name}"
        validate_method_name!(full_name)
        @entries[full_name] = Entry.new(
          callable: callable,
          signature: build_signature(callable),
          description: extract_metadata(descriptions, method_name)&.to_s,
          returns: extract_metadata(returns, method_name),
          deprecated: normalize_deprecated(extract_metadata(deprecated, method_name)),
          params_schema: extract_metadata(params_schema, method_name)&.then { |v| v.transform_keys(&:to_s) }
        )
      end

      def normalize_deprecated(value)
        return nil unless value

        value == true ? true : value.to_s
      end

      def extract_metadata(source, method_name)
        return nil unless source.is_a?(Hash)

        sym_key = method_name.to_sym
        return source[sym_key] if source.key?(sym_key)

        source[method_name.to_s]
      end

      # only: names the methods to expose. Each is looked up on the target, so
      # it may be inherited, mixed in or handled by respond_to_missing?.
      def named_callables(target, only)
        Array(only).map(&:to_s).uniq.to_h { |name| [name, named_callable(target, name)] }
      end

      def named_callable(target, name)
        callable = begin
          target.public_method(name)
        rescue NameError
          raise ArgumentError, "#{target.inspect} has no public method '#{name}'"
        end
        reject_dangerous!(name, callable)
        callable
      end

      # Without only:, exposes the methods the target defines itself.
      def discovered_callables(target, except)
        names = defined_methods(target) - Array(except).map(&:to_s)
        names.to_h do |name|
          callable = target.method(name)
          reject_dangerous!(name, callable)
          [name, callable]
        end
      end

      def defined_methods(target)
        names = target.singleton_methods(false)
        if !target.is_a?(Module)
          names |= target.class.public_instance_methods(false) - Object.public_instance_methods
        elsif !target.is_a?(Class) && target.singleton_class.include?(target)
          names |= target.public_instance_methods(false) # module with `extend self`
        end
        names.map(&:to_s)
      end

      def reject_dangerous!(name, callable)
        return unless DANGEROUS_METHODS.include?(name) && ruby_builtin?(callable)

        raise ArgumentError, "method name '#{name}' is dangerous"
      end

      # True for a method Ruby implements itself: natively (no source location)
      # or in its bundled Ruby core ("<internal:kernel>").
      def ruby_builtin?(callable)
        location = callable.source_location
        location.nil? || location.first.start_with?("<internal:")
      end

      def validate_expose_args!(target, only, except)
        raise ArgumentError, "target must not be nil" if target.nil?
        raise ArgumentError, "cannot use both :only and :except" if only && except
      end

      def validate_method_name!(name)
        raise ArgumentError, "method name must not be empty" if name.empty?
        raise ArgumentError, "method names starting with 'rpc.' are reserved" if name.start_with?("rpc.")

        raise ArgumentError, "method name contains empty segment" if name.split(".", -1).any?(&:empty?)
        raise ArgumentError, "method '#{name}' is already registered" if @entries.key?(name)
      end

      def resolve_callable(callable, block)
        raise ArgumentError, "provide either a callable or a block, not both" if callable && block
        raise ArgumentError, "a callable or block is required" unless callable || block

        (callable || block).tap do |resolved|
          raise ArgumentError, "callable must respond to #call" unless resolved.respond_to?(:call)
        end
      end

      NATIVE_ARITY_ERROR = /\Awrong number of arguments\b/
      private_constant :NATIVE_ARITY_ERROR

      # Only called after validate_signature!, so every Hash key is a keyword
      # the callable accepts.
      def invoke_callable(callable, params)
        case params
        when Array then callable.call(*params)
        when Hash  then callable.call(**params.transform_keys(&:to_sym))
        when nil   then callable.call
        else raise InvalidParams, "params must be an Array, Hash, or nil"
        end
      rescue ArgumentError => e
        raise InvalidParams, e.message if native?(callable) && e.message.match?(NATIVE_ARITY_ERROR)

        raise
      end
    end
  end
end
