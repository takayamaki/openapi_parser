class OpenAPIParser::SchemaValidator
  class AnyOfValidator < Base
    # @param [Object] value
    # @param [OpenAPIParser::Schemas::Schema] schema
    def coerce_and_validate(value, schema, **_keyword_args)
      if value.nil? && legacy_nullable?(schema)
        return [value, nil]
      end
      discriminator = schema.discriminator
      if discriminator && !schema.root.use_3_1_features?
        return validate_discriminator_schema(discriminator, value, candidate_schemas: schema.any_of)
      end

      errors = {} if discriminator
      schema.any_of.each_with_index do |s, idx|
        coerced, err = validatable.validate_trial(value, s)
        if err.nil?
          validatable.merge_evaluated(validatable.last_evaluated)
          adopted = validatable.adopt(value, coerced)
          collect_other_members(value, schema.any_of.drop(idx + 1)) if validatable.collecting_evaluated?
          return [adopted, nil]
        end

        errors[s] = err if errors
      end
      error = discriminator_member_error(discriminator, value, errors) if errors
      [nil, error || OpenAPIParser::NotAnyOf.new(value, schema.object_reference)]
    end

    private

      # 3.1: every member that passes counts for unevaluatedProperties and
      # unevaluatedItems, not only the first one. The value is not changed.
      def collect_other_members(value, members)
        members.each do |s|
          _, err = validatable.validate_trial(value, s)
          validatable.merge_evaluated(validatable.last_evaluated) if err.nil?
        end
      end
  end
end
