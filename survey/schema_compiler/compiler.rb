# frozen_string_literal: true

# A prototype: compile an OpenAPIParser::Schemas::Schema into a tree of small
# validator objects once, then validate data with that tree.
# Each node responds to #call(value) and returns an error or nil.
# Only coerce_value: false (the default) is covered, so no node changes the value.
require "set"
require "uri"
require "date"

module OAPCompile
  class Unsupported < StandardError; end

  # Keywords the current validator uses but this prototype does not.
  # The validator ignores unevaluated* and $dynamicRef too; they are refused
  # here anyway, so that a test with them is not counted as compared.
  # Any other keyword the validator does not read ($defs, $id, content*, ...) is ignored.
  REFUSED = %w[unevaluatedProperties unevaluatedItems $dynamicRef $dynamicAnchor discriminator].freeze

  def self.regexp(pattern, schema)
    Regexp.new(pattern)
  rescue RegexpError => e
    raise Unsupported, "#{schema.object_reference}: regexp (#{e.message})"
  end

  UUID = /^[0-9a-fA-F]{8}\-[0-9a-fA-F]{4}\-[0-9a-fA-F]{4}\-[0-9a-fA-F]{4}\-[0-9a-fA-F]{12}$/
  DATE = /^\d{4}-\d{2}-\d{2}$/

  # The existing helper modules, reused for the numeric and property-count checks.
  NUMERIC = Object.new.extend(OpenAPIParser::SchemaValidator::Enumable,
                              OpenAPIParser::SchemaValidator::MinimumMaximum,
                              OpenAPIParser::SchemaValidator::MultipleOf)
  PROPS_NUMBER = Object.new.extend(OpenAPIParser::SchemaValidator::PropertiesNumber)

  def self.type_error(value, schema) = OpenAPIParser::ValidateError.build_error_result(value, schema)[1]

  # `nullable` is a 3.0 keyword; a 3.1 document ignores it.
  def self.legacy_nullable?(schema) = schema.nullable && !schema.root.use_3_1_features?

  # `enum` on objects and arrays, compared as a whole.
  class EnumCheck
    def initialize(schema)
      @enum = schema.enum
      @ref = schema.object_reference
    end

    def call(value) = @enum.include?(value) ? nil : OpenAPIParser::NotEnumInclude.new(value, @ref)
  end

  # --- leaves -------------------------------------------------------------

  Ok = Object.new
  def Ok.call(_value) = nil

  class Fail
    def initialize(schema) = @ref = schema.object_reference
    def call(_value) = OpenAPIParser::FalseSchemaError.new(@ref)
  end

  # A box filled after compiling, so that a recursive $ref can point to itself.
  class Ref
    attr_writer :target
    def call(value) = @target.call(value)
  end

  # All children in order; the first error wins (validate_in_order without coercion).
  class Seq
    def initialize(nodes) = @nodes = nodes

    def call(value)
      @nodes.each do |n|
        err = n.call(value)
        return err if err
      end
      nil
    end
  end

  class Const
    def initialize(schema)
      @const = schema.const
      @label = "const #{schema.const.inspect}"
      @ref = schema.object_reference
    end

    def call(value) = value == @const ? nil : OpenAPIParser::ValidateError.new(value, @label, @ref)
  end

  class Not
    def initialize(node, schema)
      @node = node
      @ref = schema.object_reference
    end

    def call(value) = @node.call(value) ? nil : OpenAPIParser::NotSchemaMatched.new(value, @ref)
  end

  # --- composition --------------------------------------------------------

  class AnyOf
    def initialize(nodes, schema)
      @nodes = nodes
      @nullable = OAPCompile.legacy_nullable?(schema)
      @ref = schema.object_reference
    end

    def call(value)
      return nil if value.nil? && @nullable
      return nil if @nodes.any? { |n| n.call(value).nil? }

      OpenAPIParser::NotAnyOf.new(value, @ref)
    end
  end

  class OneOf
    def initialize(nodes, schema)
      @nodes = nodes
      @nullable = OAPCompile.legacy_nullable?(schema)
      @ref = schema.object_reference
    end

    def call(value)
      return nil if value.nil? && @nullable
      return nil if @nodes.count { |n| n.call(value).nil? } == 1

      OpenAPIParser::NotOneOf.new(value, @ref)
    end
  end

  # `if` picks `then` or `else`; `if` itself never fails the value.
  class IfThenElse
    def initialize(if_node, then_node, else_node)
      @if = if_node
      @then = then_node
      @else = else_node
    end

    def call(value)
      if @if.call(value)
        @else&.call(value)
      else
        @then&.call(value)
      end
    end
  end

  class AllOf
    def initialize(nodes, schema)
      @nodes = nodes
      @nullable = OAPCompile.legacy_nullable?(schema)
      @ref = schema.object_reference
      # The leftover-key check depends only on the members, so decide it now.
      known = []
      patterns = []
      allow_extra = false
      schema.all_of.each do |s|
        if s.type == "object"
          known.concat((s.properties || {}).keys)
          patterns.concat((s.pattern_properties || {}).keys.map { |p| OAPCompile.regexp(p, s) })
          allow_extra = true if s.additional_properties
        else
          allow_extra = true # a non-object member clears the leftover keys
        end
      end
      @known = known.to_set.freeze
      @patterns = patterns.freeze
      @allow_extra = allow_extra
    end

    def call(value)
      return nil if value.nil? && @nullable

      @nodes.each do |n|
        err = n.call(value)
        return err if err
      end
      return nil if @allow_extra || !value.is_a?(Hash)

      extra = value.keys.reject { |k| @known.include?(k) || @patterns.any? { |re| k =~ re } }
      extra.empty? ? nil : OpenAPIParser::NotExistPropertyDefinition.new(extra, @ref)
    end
  end

  # --- types ----------------------------------------------------------------

  class StringType
    def initialize(schema)
      @schema = schema
      @binary = schema.format == "binary"
      checks = []
      if schema.enum
        enum = schema.enum
        checks << ->(v) { enum.include?(v) ? nil : OpenAPIParser::NotEnumInclude.new(v, schema.object_reference) }
      end
      if schema.pattern
        re = OAPCompile.regexp(schema.pattern, schema) # once, not per value
        checks << ->(v) { v =~ re ? nil : OpenAPIParser::InvalidPattern.new(v, schema.pattern, schema.object_reference, schema.example) }
      end
      if (max = schema.maxLength)
        checks << ->(v) { v.size > max ? OpenAPIParser::MoreThanMaxLength.new(v, schema.object_reference) : nil }
      end
      if (min = schema.minLength)
        checks << ->(v) { v.size < min ? OpenAPIParser::LessThanMinLength.new(v, schema.object_reference) : nil }
      end
      case schema.format
      when "email"
        checks << ->(v) { v.match?(URI::MailTo::EMAIL_REGEXP) ? nil : OpenAPIParser::InvalidEmailFormat.new(v, schema.object_reference) }
      when "uuid"
        checks << ->(v) { v.match?(UUID) ? nil : OpenAPIParser::InvalidUUIDFormat.new(v, schema.object_reference) }
      when "date"
        checks << lambda do |v|
          next OpenAPIParser::InvalidDateFormat.new(v, schema.object_reference) unless v =~ DATE

          Date.iso8601(v)
          nil
        rescue ArgumentError
          OpenAPIParser::InvalidDateFormat.new(v, schema.object_reference)
        end
      when "date-time"
        checks << lambda do |v|
          DateTime.rfc3339(v)
          nil
        rescue ArgumentError
          OpenAPIParser::InvalidDateTimeFormat.new(v, schema.object_reference)
        end
      end
      @checks = checks.freeze
    end

    def call(value)
      unless value.is_a?(String)
        return nil if @binary

        return OAPCompile.type_error(value, @schema)
      end
      @checks.each do |c|
        err = c.call(value)
        return err if err
      end
      nil
    end
  end

  class IntegerType
    def initialize(schema)
      @schema = schema
      @float_ok = schema.root.use_3_1_features? # 3.1: 1.0 is an integer
      @enum = !schema.enum.nil?
      @multiple_of = !schema.multipleOf.nil?
      @range = !!(schema.minimum || schema.maximum || schema.exclusiveMinimum.is_a?(Numeric) || schema.exclusiveMaximum.is_a?(Numeric))
    end

    def integer?(value)
      return true if value.is_a?(Integer)
      return false unless value.is_a?(Float) && value.finite? && value == value.floor

      @float_ok
    end

    def call(value)
      return OAPCompile.type_error(value, @schema) unless integer?(value)

      OAPCompile.numeric_checks(value, @schema, @enum, @multiple_of, @range)
    end
  end

  class NumberType
    def initialize(schema, integer)
      @schema = schema
      @integer = integer
      @enum = !schema.enum.nil?
      @multiple_of = !schema.multipleOf.nil?
      @range = !!(schema.minimum || schema.maximum || schema.exclusiveMinimum.is_a?(Numeric) || schema.exclusiveMaximum.is_a?(Numeric))
    end

    def call(value)
      return @integer.call(value) if value.is_a?(Integer)
      return OAPCompile.type_error(value, @schema) unless value.is_a?(Numeric)

      OAPCompile.numeric_checks(value, @schema, @enum, @multiple_of, @range)
    end
  end

  def self.numeric_checks(value, schema, enum, multiple_of, range)
    if enum
      _, err = NUMERIC.check_enum_include(value, schema)
      return err if err
    end
    if multiple_of
      _, err = NUMERIC.check_multiple_of(value, schema)
      return err if err
    end
    if range
      _, err = NUMERIC.check_minimum_maximum(value, schema)
      return err if err
    end
    nil
  end

  class BooleanType
    def initialize(schema)
      @schema = schema
      @enum = schema.enum
    end

    def call(value)
      return OAPCompile.type_error(value, @schema) unless value == true || value == false
      return nil if @enum.nil? || @enum.include?(value)

      OpenAPIParser::NotEnumInclude.new(value, @schema.object_reference)
    end
  end

  class ObjectType
    # @param patterns [Array<Array(Regexp, #call)>] patternProperties, in order
    # @param names [#call, nil] propertyNames
    # @param dependent_schemas [Array<Array(String, #call)>]
    def initialize(schema, props, patterns, additional, names, dependent_schemas, in_all_of)
      @schema = schema
      @ref = schema.object_reference
      @props = props.freeze
      @patterns = patterns.empty? ? nil : patterns.freeze
      @names = names
      # Under allOf, keys outside `properties` are left to the allOf check.
      @additional = in_all_of ? nil : additional
      @reject_extra = !in_all_of && schema.additional_properties == false
      @required = schema.required&.dup&.freeze
      @dependent = schema.dependent_required.is_a?(Hash) ? schema.dependent_required : nil
      @dependent_schemas = dependent_schemas.empty? ? nil : dependent_schemas.freeze
      @count = !!(schema.minProperties || schema.maxProperties)
      @enum = schema.enum && EnumCheck.new(schema)
    end

    def call(value)
      return OAPCompile.type_error(value, @schema) unless value.is_a?(Hash)

      if @names
        value.each_key do |k|
          err = @names.call(k)
          return err if err
        end
      end

      extra = nil
      value.each do |k, v|
        if @patterns && (matched = @patterns.select { |re, _| k =~ re }).any?
          # `properties` first, then each matching pattern, the first error wins
          if (node = @props[k])
            err = node.call(v)
            return err if err
          end
          matched.each do |_, n|
            err = n.call(v)
            return err if err
          end
        elsif (node = @props[k])
          err = node.call(v)
          return err if err
        elsif @additional
          err = @additional.call(v)
          return err if err
        elsif @reject_extra && k != "discriminator"
          (extra ||= []) << k
        end
      end
      return OpenAPIParser::NotExistPropertyDefinition.new(extra, @ref) if extra

      if @required
        missing = @required.reject { |k| value.key?(k) }
        return OpenAPIParser::NotExistRequiredKey.new(missing.uniq, @ref) unless missing.empty?
      end

      @dependent&.each do |property, keys|
        next unless value.key?(property) && keys.is_a?(Array)

        missing = keys.reject { |k| value.key?(k) }
        return OpenAPIParser::NotExistDependentRequiredKey.new(property, missing, @ref) unless missing.empty?
      end

      if @enum
        err = @enum.call(value)
        return err if err
      end

      @dependent_schemas&.each do |property, node|
        next unless value.key?(property)

        err = node.call(value)
        return err if err
      end

      return nil unless @count

      _, err = PROPS_NUMBER.check_properties_number(value, @schema)
      err
    end
  end

  class ArrayType
    def initialize(schema, prefix, items, contains)
      @schema = schema
      @ref = schema.object_reference
      @prefix = prefix.freeze
      @items = items || Ok
      @max = schema.maxItems
      @min = schema.minItems
      @unique = schema.uniqueItems
      @enum = schema.enum && EnumCheck.new(schema)
      @contains = contains
      @min_contains = count_limit(schema.minContains)
      @max_contains = count_limit(schema.maxContains)
    end

    def call(value)
      return OAPCompile.type_error(value, @schema) unless value.is_a?(Array)
      return OpenAPIParser::MoreThanMaxItems.new(value, @ref) if @max && value.length > @max
      return OpenAPIParser::LessThanMinItems.new(value, @ref) if @min && value.length < @min
      return OpenAPIParser::NotUniqueItems.new(value, @ref) if @unique && value.length != value.uniq.length

      if @contains
        count = value.count { |item| @contains.call(item).nil? }
        return OpenAPIParser::MoreThanMaxContains.new(value, @ref) if @max_contains && count > @max_contains
        return OpenAPIParser::LessThanMinContains.new(value, @ref) if @min_contains && count < @min_contains
        return OpenAPIParser::NotContains.new(value, @ref) if count.zero? && !@min_contains
      end

      value.each_with_index do |v, i|
        err = (@prefix[i] || @items).call(v)
        return err if err
      end
      @enum&.call(value)
    end

    private

      # minContains / maxContains count only when they are non-negative integers (2.0 counts).
      def count_limit(number)
        number.is_a?(Numeric) && number.finite? && number >= 0 && number == number.to_i ? number : nil
      end
  end

  # Picks the type node for a value at run time: for `type: [a, b]` and for no `type`.
  class TypeDispatch
    def initialize(schema, candidates, nil_result, mismatch_is_error)
      @schema = schema
      @candidates = candidates.freeze # [[type_name, node], ...] in the order pick_type tries them
      @nil_result = nil_result
      @mismatch_is_error = mismatch_is_error
      @binary_string = schema.format == "binary" && schema.type.is_a?(Array) && schema.type.include?("string")
      @integer = candidates.assoc("integer")&.last
    end

    def call(value)
      return @nil_result.call(value) if value.nil?
      return @candidates.assoc("string").last.call(value) if @binary_string && !value.is_a?(String)

      @candidates.each do |type, node|
        return node.call(value) if matches?(type, value)
      end
      @mismatch_is_error ? OAPCompile.type_error(value, @schema) : nil
    end

    private

      def matches?(type, value)
        case type
        when "string"  then value.is_a?(String)
        when "integer" then @integer.integer?(value)
        when "number"  then value.is_a?(Numeric)
        when "boolean" then value == true || value == false
        when "array"   then value.is_a?(Array)
        when "object"  then value.is_a?(Hash)
        when "null"    then false # nil is handled before
        end
      end
  end

  # A single `type`: nil goes to the nil check, everything else to one node.
  class Single
    def initialize(node, nil_result)
      @node = node
      @nil_result = nil_result
    end

    def call(value) = value.nil? ? @nil_result.call(value) : @node.call(value)
  end

  class NilCheck
    def initialize(schema)
      @schema = schema
      type = schema.type
      @ok = OAPCompile.legacy_nullable?(schema) || type == "null" || (type.is_a?(Array) && type.include?("null"))
      @enum_only = !@ok && type.nil?
    end

    def call(value)
      return nil if @ok
      if @enum_only
        _, err = NUMERIC.check_enum_include(value, @schema)
        return err
      end
      OpenAPIParser::NotNullError.new(@schema.object_reference)
    end
  end

  # --- the compiler -------------------------------------------------------

  class Compiler
    VALUE_TYPES = %w[object array string integer number boolean].freeze

    def initialize
      @cache = {}
    end

    # @return [#call] a node; call(value) returns an error or nil
    def compile(schema, in_all_of: false)
      return Ok if schema.nil?

      key = [schema.object_id, in_all_of]
      return @cache[key] if @cache.key?(key)

      ref = Ref.new
      @cache[key] = ref
      node = build(schema, in_all_of)
      ref.target = node
      @cache[key] = node
    end

    private

      def build(schema, in_all_of)
        unless schema.is_a?(OpenAPIParser::Schemas::Schema)
          raise Unsupported, "#{schema.object_reference}: unresolved reference (#{schema.class})"
        end
        return build_with_ref(schema, in_all_of) if schema.is_a?(OpenAPIParser::Schemas::SchemaWithRef)

        raw = schema.raw_schema
        return Ok if raw == true
        return Fail.new(schema) if raw == false

        refused = raw.keys & REFUSED
        raise Unsupported, "#{schema.object_reference}: #{refused.join(', ')}" unless refused.empty?

        nodes = []
        nodes << Const.new(schema) if raw.key?("const")
        nodes << Not.new(compile(schema.not), schema.not) if schema.not.is_a?(OpenAPIParser::Schemas::Schema)

        body = without_composition(schema, in_all_of)
        compositions = []
        compositions << AnyOf.new(schema.any_of.map { |s| compile(s) }, schema) if schema.any_of
        if schema.all_of
          if (bad = schema.all_of.find { |s| !s.is_a?(OpenAPIParser::Schemas::Schema) })
            raise Unsupported, "#{bad.object_reference}: unresolved reference (#{bad.class})"
          end

          members = schema.all_of.partition(&:type).flatten
          compositions << AllOf.new(members.map { |s| compile(s, in_all_of: true) }, schema)
        end
        compositions << OneOf.new(schema.one_of.map { |s| compile(s) }, schema) if schema.one_of
        if schema.if_schema
          compositions << IfThenElse.new(compile(schema.if_schema),
                                         schema.then_schema && compile(schema.then_schema),
                                         schema.else_schema && compile(schema.else_schema))
        end

        if compositions.empty?
          nodes << body
        elsif schema.type
          nodes.push(body, *compositions)
        else
          nodes.push(*compositions, body)
        end
        nodes.one? ? nodes.first : Seq.new(nodes)
      end

      # `$ref` with keywords next to it: both apply, the one with `type` first.
      # An unresolved target leaves only the keywords next to it.
      def build_with_ref(schema, in_all_of)
        target = schema.ref_target
        siblings = schema.ref_siblings
        return compile(siblings, in_all_of: in_all_of) unless target.is_a?(OpenAPIParser::Schemas::Schema)

        Seq.new([target, siblings].partition(&:type).flatten.map { |s| compile(s, in_all_of: in_all_of) })
      end

      def without_composition(schema, in_all_of)
        nil_result = NilCheck.new(schema)
        type = schema.type
        case type
        when String
          # 3.1 `type: "null"`: nil passes in NilCheck, anything else is a type error
          return Single.new(->(x) { OAPCompile.type_error(x, schema) }, nil_result) if type == "null"

          node = type_node(type, schema, in_all_of)
          node ? Single.new(node, nil_result) : Single.new(Ok, nil_result)
        when Array
          TypeDispatch.new(schema, type.map { |t| [t, type_node(t, schema, in_all_of)] }.select(&:last), nil_result, true)
        else
          TypeDispatch.new(schema, VALUE_TYPES.map { |t| [t, type_node(t, schema, in_all_of)] }, nil_result, false)
        end
      end

      def type_node(type, schema, in_all_of)
        case type
        when "string"  then StringType.new(schema)
        when "integer" then IntegerType.new(schema)
        when "number"  then NumberType.new(schema, IntegerType.new(schema))
        when "boolean" then BooleanType.new(schema)
        when "object"
          raise Unsupported, "#{schema.object_reference}: discriminator" if schema.discriminator

          props = (schema.properties || {}).transform_values { |s| compile(s) }
          patterns = (schema.pattern_properties || {}).map { |p, s| [OAPCompile.regexp(p, schema), compile(s)] }
          additional = schema.additional_properties.is_a?(OpenAPIParser::Schemas::Schema) ? compile(schema.additional_properties) : nil
          names = schema.property_names && compile(schema.property_names)
          dependent_schemas = schema.dependent_schemas.is_a?(Hash) ? schema.dependent_schemas.map { |k, s| [k, compile(s)] } : []
          ObjectType.new(schema, props, patterns, additional, names, dependent_schemas, in_all_of)
        when "array"
          contains = schema.contains.is_a?(OpenAPIParser::Schemas::Schema) ? compile(schema.contains) : nil
          ArrayType.new(schema, (schema.prefix_items || []).map { |s| compile(s) }, schema.items && compile(schema.items), contains)
        end
      end
  end
end
