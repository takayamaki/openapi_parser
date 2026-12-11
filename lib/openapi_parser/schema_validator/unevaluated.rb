class OpenAPIParser::SchemaValidator
  # 3.1: `unevaluatedProperties` and `unevaluatedItems`.
  #
  # Validation keeps no record of what it evaluated. When a schema with these
  # keywords has passed all its other keywords, this works out which
  # properties or items were evaluated, from the schema and the validated
  # value. It follows the keywords that apply to the same value. `allOf`,
  # `$ref` and `dependentSchemas` passed with their owner, so they are followed
  # as they are. `anyOf`, `oneOf`, `if` and `contains` members are checked
  # again without coercion, as `valid_without_coercion?` does, and only the
  # members that pass are followed.
  class Unevaluated < Base
    # The properties or items found evaluated so far.
    class Found
      attr_reader :names

      def initialize
        @names = {}
        @all = false
      end

      def add(name)
        @names[name] = true
      end

      def all!
        @all = true
      end

      def all?
        @all
      end

      def include?(name)
        @all || @names.key?(name)
      end
    end

    EMPTY_ARRAY = [].freeze

    # Included in Schema, so that validation looks up the owner once for each schema.
    # A module, so that SchemaWithRef does not pass it on to the referenced schema.
    module Owner
      # @return [OpenAPIParser::Schemas::Schema, nil] see Unevaluated.owner
      def unevaluated_owner
        return @unevaluated_owner if defined?(@unevaluated_owner)

        @unevaluated_owner = OpenAPIParser::SchemaValidator::Unevaluated.owner(self)
      end
    end

    class << self
      # @param [Object] schema
      # @return [OpenAPIParser::Schemas::Schema, nil] the schema whose unevaluatedProperties
      #   and unevaluatedItems apply when the given schema passes
      def owner(schema)
        if schema.is_a?(OpenAPIParser::Schemas::SchemaWithRef)
          siblings = schema.ref_siblings
          return keywords?(siblings) ? siblings : nil
        end
        return nil unless schema.is_a?(OpenAPIParser::Schemas::Schema) && keywords?(schema)

        # The keywords next to `$ref` are checked with the `$ref`, so that they
        # see what the referenced schema evaluated.
        parent = schema.parent
        return nil if parent.is_a?(OpenAPIParser::Schemas::SchemaWithRef) && parent.ref_siblings.equal?(schema)

        schema
      end

      private

        def keywords?(schema)
          !(schema.unevaluated_properties.nil? && schema.unevaluated_items.nil?)
        end
    end

    # Check the properties and items that no keyword evaluated.
    # @param [Object] value the value given to the schema
    # @param [Object] coerced the value returned by the other keywords
    # @param [OpenAPIParser::Schemas::Schema] schema the schema that passed
    # @param [OpenAPIParser::Schemas::Schema] owner the schema with the keywords
    # @return [Array] coerced value and error
    def check(value, coerced, schema, owner, parent_all_of: false, parent_discriminator_schemas: EMPTY_ARRAY, **_keyword_args)
      target = OpenAPIParser::SchemaValidator.json_value?(coerced) ? coerced : value
      err = if target.is_a?(Hash) && owner.unevaluated_properties
              check_properties(target, schema, owner, parent_all_of, parent_discriminator_schemas)
            elsif target.is_a?(Array) && owner.unevaluated_items
              check_items(target, schema, owner, parent_all_of, parent_discriminator_schemas)
            end
      err ? [nil, err] : [coerced, nil]
    end

    private

      def check_properties(target, schema, owner, all_of, parents)
        found = Found.new
        collect(schema, target, found, all_of, parents, true)
        names = target.keys.reject { |name| found.include?(name) }
        return nil if names.empty?

        sub_schema = owner.unevaluated_properties
        return OpenAPIParser::NotExistPropertyDefinition.new(names, owner.object_reference) if sub_schema.raw_schema == false

        names.each do |name|
          coerced, err = validatable.validate_schema(target[name], sub_schema)
          return err if err

          target[name] = coerced if @coerce_value
        end
        nil
      end

      def check_items(target, schema, owner, all_of, parents)
        found = Found.new
        collect(schema, target, found, all_of, parents, true)
        return nil if found.all?

        sub_schema = owner.unevaluated_items
        target.each_index do |idx|
          next if found.include?(idx)

          coerced, err = validatable.validate_schema(target[idx], sub_schema)
          return err if err

          target[idx] = coerced if @coerce_value
        end
        nil
      end

      # Add what a passed schema evaluated in the value, and follow the keywords
      # that apply to the same value.
      # @param [Boolean] all_of the schema is checked as an allOf member (parent_all_of)
      # @param [Array] parents parent_discriminator_schemas the schema is checked with
      # @param [Boolean] start the schema with the keywords being checked
      def collect(schema, value, found, all_of, parents, start = false)
        return if found.all?
        return unless schema.is_a?(OpenAPIParser::Schemas::Schema) && schema.raw_schema.is_a?(Hash)

        # Another schema with these keywords passed, so they took the rest.
        unless start
          inner = self.class.owner(schema)
          if inner && (value.is_a?(Hash) ? inner.unevaluated_properties : inner.unevaluated_items)
            found.all!
            return
          end
        end

        if schema.is_a?(OpenAPIParser::Schemas::SchemaWithRef)
          target = schema.ref_target
          collect(target, value, found, all_of, parents) if target.is_a?(OpenAPIParser::Schemas::Schema)
          collect(schema.ref_siblings, value, found, all_of, parents)
          return
        end

        composition = schema.any_of || schema.all_of || schema.one_of || schema.if_schema
        if value.is_a?(Hash)
          collect_object(schema, value, found, all_of, composition ? parents + [schema] : parents)
        elsif value.is_a?(Array)
          collect_array(schema, value, found)
        end
        return if found.all?

        collect_composition(schema, value, found, all_of, parents) if composition
        collect_dependent_schemas(schema, value, found) if value.is_a?(Hash)
      end

      # ObjectValidator: properties, patternProperties and additionalProperties.
      def collect_object(schema, value, found, all_of, parents)
        discriminator = schema.discriminator
        if discriminator && schema.root.use_legacy_all_of_discriminator? && !parents.include?(schema)
          # ObjectValidator checks the mapped schema instead of the keywords here.
          collect_discriminator(discriminator, value, found, nil, parents + [schema])
          return
        end

        raw_additional = schema.raw_schema['additionalProperties']
        additional = schema.additional_properties
        # `additionalProperties: true` evaluates every other property. A schema
        # evaluates them unless the object is checked as an allOf member,
        # where ObjectValidator does not check it.
        if raw_additional == true || (!all_of && additional.is_a?(OpenAPIParser::Schemas::Schema))
          found.all!
          return
        end

        properties = schema.properties
        properties&.each_key { |name| found.add(name) if value.key?(name) }
        pattern_properties = schema.pattern_properties
        return if pattern_properties.nil? || pattern_properties.empty?

        value.each_key do |name|
          found.add(name) if pattern_properties.each_key.any? { |pattern| name =~ regexp(pattern) }
        end
      end

      # ArrayValidator: prefixItems, items and contains.
      def collect_array(schema, value, found)
        if schema.items
          found.all!
          return
        end

        prefix_items = schema.prefix_items
        [prefix_items.size, value.size].min.times { |idx| found.add(idx) } if prefix_items

        contains = schema.contains
        return unless contains.is_a?(OpenAPIParser::Schemas::Schema)

        value.each_with_index do |item, idx|
          found.add(idx) if !found.include?(idx) && validatable.valid_without_coercion?(item, contains)
        end
      end

      def collect_composition(schema, value, found, all_of, parents)
        # AllOfValidator: every member passed.
        schema.all_of&.each { |s| collect(s, value, found, true, parents) }

        collect_members(schema, schema.any_of, value, found) if schema.any_of
        collect_members(schema, schema.one_of, value, found) if schema.one_of

        # IfThenElseValidator
        if_schema = schema.if_schema
        return unless if_schema

        if validatable.valid_without_coercion?(value, if_schema)
          collect(if_schema, value, found, false, EMPTY_ARRAY)
          collect(schema.then_schema, value, found, false, EMPTY_ARRAY)
        else
          collect(schema.else_schema, value, found, false, EMPTY_ARRAY)
        end
      end

      # AnyOfValidator and OneOfValidator: the members that pass.
      def collect_members(schema, members, value, found)
        discriminator = schema.discriminator
        if discriminator && !schema.root.use_3_1_features?
          # 3.0: the discriminator picks the member.
          collect_discriminator(discriminator, value, found, members, EMPTY_ARRAY)
          return
        end

        members.each do |s|
          break if found.all?

          collect(s, value, found, false, EMPTY_ARRAY) if validatable.valid_without_coercion?(value, s)
        end
      end

      # Base#validate_discriminator_schema: the mapped schema passed.
      def collect_discriminator(discriminator, value, found, candidates, parents)
        return unless value.is_a?(Hash)

        _, resolved = resolve_discriminator_schema(discriminator, value, candidates) do |target|
          discriminator.root.find_object(target)
        end
        collect(resolved, value, found, false, parents)
      end

      # ObjectValidator#check_dependent_schemas: the schemas for the properties the object has.
      def collect_dependent_schemas(schema, value, found)
        dependent_schemas = schema.dependent_schemas
        return unless dependent_schemas.is_a?(Hash)

        dependent_schemas.each do |property, sub_schema|
          collect(sub_schema, value, found, false, EMPTY_ARRAY) if value.key?(property)
        end
      end
  end
end

OpenAPIParser::Schemas::Schema.include(OpenAPIParser::SchemaValidator::Unevaluated::Owner)
