class OpenAPIParser::SchemaValidator
  # 3.1: `unevaluatedProperties` and `unevaluatedItems`.
  #
  # While a schema with one of them (the owner) is checked, the validator
  # records only what validation alone can tell: which `anyOf` / `oneOf`
  # members passed, whether `if` passed, which items matched `contains`, and
  # which schema a discriminator picked (Record). After the other keywords of
  # the owner pass, the properties and items they evaluated are counted from
  # the schemas, following the keywords that apply to the same value
  # (Walk).
  module Unevaluated
    # The results recorded while an owner is checked. Keys are the schema
    # objects that have the keyword, so a schema reused through `$ref` on the
    # same value shares one entry. Each entry is the union of the results, so
    # a schema checked twice on the same value counts both times, like a
    # value changed by coercion in between.
    # A check that can fail without failing the whole value, like an `anyOf`
    # member, records into a Record of its own, which is merged only when the
    # check passes (SchemaValidator#validate_trial).
    # The Hashes are made when something is recorded, since most owners
    # have only some of the keywords.
    class Record
      EMPTY = {}.freeze

      def initialize
        @any_of = nil
        @one_of = nil
        @if = nil
        @contains = nil
        @discriminator = nil
      end

      # @param [OpenAPIParser::Schemas::Schema] schema
      # @param [Array<Integer>] indexes the members that passed
      def record_any_of(schema, indexes)
        @any_of = add(@any_of, schema, indexes)
      end

      # @param [OpenAPIParser::Schemas::Schema] schema
      # @param [Integer] index the member that passed
      def record_one_of(schema, index)
        @one_of = add(@one_of, schema, [index])
      end

      # @param [OpenAPIParser::Schemas::Schema] schema
      # @param [Boolean] passed
      def record_if(schema, passed)
        @if = add(@if, schema, [passed])
      end

      # @param [OpenAPIParser::Schemas::Schema] schema
      # @param [Array<Integer>] offsets the items that matched
      def record_contains(schema, offsets)
        @contains = add(@contains, schema, offsets)
      end

      # @param [OpenAPIParser::Schemas::Discriminator] discriminator
      # @param [OpenAPIParser::Schemas::Schema] schema the schema it picked
      def record_discriminator(discriminator, schema)
        @discriminator = add(@discriminator, discriminator, [schema])
      end

      # Add what a passed check recorded.
      # @param [Record] other
      def merge!(other)
        @any_of = merge_hash(@any_of, other.any_of)
        @one_of = merge_hash(@one_of, other.one_of)
        @if = merge_hash(@if, other.if)
        @contains = merge_hash(@contains, other.contains)
        @discriminator = merge_hash(@discriminator, other.discriminator)
        self
      end

      # Each returns a Hash from the key to an Array of the results.
      def any_of = @any_of || EMPTY
      def one_of = @one_of || EMPTY
      def if = @if || EMPTY
      def contains = @contains || EMPTY
      def discriminator = @discriminator || EMPTY

      private

        def add(hash, key, results)
          hash ||= {}.compare_by_identity
          current = hash[key]
          hash[key] = current ? current | results : results
          hash
        end

        def merge_hash(hash, other)
          other.each { |key, results| hash = add(hash, key, results) }
          hash
        end
    end

    class << self
      # @param [OpenAPIParser::Schemas::Schema] schema the owner, as it was given to validate_schema
      # @param [Hash] value
      # @param [Record] record
      # @param [Boolean] parent_all_of the owner was checked as an `allOf` member
      # @return [Array<String>] the names that no keyword evaluated
      def unevaluated_properties(schema, value, record, parent_all_of)
        walk = PropertyWalk.new(value, record)
        all = catch(:all) do
          walk.visit(schema, parent_all_of, true)
          false
        end
        return [] if all

        value.keys.reject { |name| walk.evaluated.include?(name) }
      end

      # @param [OpenAPIParser::Schemas::Schema] schema the owner, as it was given to validate_schema
      # @param [Array] value
      # @param [Record] record
      # @return [Array<Integer>] the offsets that no keyword evaluated
      def unevaluated_items(schema, value, record)
        walk = ItemWalk.new(value, record)
        all = catch(:all) do
          walk.visit(schema, true)
          false
        end
        return [] if all

        (walk.prefix...value.size).reject { |idx| walk.evaluated.include?(idx) }
      end
    end

    # The parts of the two walks that follow the keywords applying to the same value.
    module SameValue
      private

        # The schemas reached from a passed schema that applied to the same value
        # and passed too. The block takes the schema and whether it is an `allOf` member.
        def each_passed_in_place(schema)
          schema.all_of&.each { |member| yield member, true }

          if (members = schema.any_of) && (indexes = @record.any_of[schema])
            indexes.each { |idx| yield members[idx], false }
          end

          if (members = schema.one_of) && (indexes = @record.one_of[schema])
            indexes.each { |idx| yield members[idx], false }
          end

          if schema.if_schema && (results = @record.if[schema])
            if results.include?(true)
              yield schema.if_schema, false
              yield schema.then_schema, false if schema.then_schema
            end
            yield schema.else_schema, false if results.include?(false) && schema.else_schema
          end
        end
    end

    # Counts the property names evaluated for an object.
    class PropertyWalk
      include SameValue

      # @return [Set<String>]
      attr_reader :evaluated

      def initialize(value, record)
        @value = value
        @record = record
        @evaluated = Set.new
        @dispatching = nil
        @regexps = nil
      end

      # Throws :all when every property is evaluated.
      # @param [OpenAPIParser::Schemas::Schema] schema a schema that passed for the value
      # @param [Boolean] parent_all_of the schema was checked as an `allOf` member,
      #   so ObjectValidator did not check its `additionalProperties`
      # @param [Boolean] owner the schema is the owner itself
      def visit(schema, parent_all_of, owner = false)
        return unless schema.is_a?(OpenAPIParser::Schemas::Schema)

        if schema.is_a?(OpenAPIParser::Schemas::SchemaWithRef)
          visit(schema.ref_target, parent_all_of)
          visit(schema.ref_siblings, parent_all_of, owner)
          return
        end
        return unless schema.raw_schema.is_a?(Hash)

        # unevaluatedProperties of a passed schema evaluated the rest
        throw :all, true if !owner && schema.unevaluated_properties

        return if visit_discriminator(schema)

        count_object_keywords(schema, parent_all_of)

        schema.dependent_schemas&.each do |name, sub_schema|
          visit(sub_schema, false) if @value.key?(name)
        end
        each_passed_in_place(schema) { |s, all_of_member| visit(s, all_of_member) }
      end

      private

        # The schema a discriminator picked. ObjectValidator dispatches the
        # whole object for the 3.0 allOf discriminator, without checking its
        # own keywords, and the picked schema checks it again with the
        # discriminator schema as a parent.
        # @return [Boolean] whether the schema's own keywords were skipped
        def visit_discriminator(schema)
          discriminator = schema.discriminator
          return false unless discriminator

          picked = @record.discriminator[discriminator]
          return false unless picked

          # anyOf / oneOf in 3.0 picked a member by discriminator
          if schema.any_of || schema.one_of
            picked.each { |s| visit(s, false) }
            return false
          end
          return false if @dispatching&.include?(schema)

          (@dispatching ||= []).push(schema)
          picked.each { |s| visit(s, false) }
          @dispatching&.pop
          true
        end

        # Same as ObjectValidator: properties and patternProperties evaluate the
        # names they cover. additionalProperties evaluates the rest when it is a
        # schema that was checked (not for an allOf member), or when it is
        # `true`.
        def count_object_keywords(schema, parent_all_of)
          additional = schema.additional_properties
          throw :all, true if !parent_all_of && additional.is_a?(OpenAPIParser::Schemas::Schema)
          throw :all, true if schema.raw_schema['additionalProperties'] == true

          properties = schema.properties
          patterns = schema.pattern_properties
          return if properties.nil? && patterns.nil?

          @value.each_key do |name|
            next if @evaluated.include?(name)

            if properties&.key?(name) || patterns&.any? { |pattern, _| name =~ regexp(pattern) }
              @evaluated << name
            end
          end
        end

        def regexp(pattern)
          (@regexps ||= {})[pattern] ||= /#{pattern}/
        end
    end

    # Counts the offsets evaluated for an array.
    class ItemWalk
      include SameValue

      # @return [Integer] prefixItems evaluated the offsets before it
      attr_reader :prefix
      # @return [Set<Integer>] offsets that contains matched
      attr_reader :evaluated

      def initialize(value, record)
        @value = value
        @record = record
        @prefix = 0
        @evaluated = Set.new
      end

      # Throws :all when every item is evaluated.
      def visit(schema, owner = false)
        return unless schema.is_a?(OpenAPIParser::Schemas::Schema)

        if schema.is_a?(OpenAPIParser::Schemas::SchemaWithRef)
          visit(schema.ref_target)
          visit(schema.ref_siblings, owner)
          return
        end
        return unless schema.raw_schema.is_a?(Hash)

        # unevaluatedItems of a passed schema evaluated the rest, and so does items
        throw :all, true if !owner && schema.unevaluated_items
        throw :all, true if schema.items

        prefix_items = schema.prefix_items
        @prefix = [[prefix_items.size, @value.size].min, @prefix].max if prefix_items
        offsets = @record.contains[schema]
        @evaluated.merge(offsets) if offsets

        each_passed_in_place(schema) { |s, _all_of_member| visit(s) }
      end
    end
  end
end
