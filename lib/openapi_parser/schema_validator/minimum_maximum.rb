class OpenAPIParser::SchemaValidator
  module MinimumMaximum
    # check minimum and maximum value by schema
    # @param [Object] value
    # @param [OpenAPIParser::Schemas::Schema] schema
    def check_minimum_maximum(value, schema)
      has_min_or_max = schema.minimum || schema.maximum
      has_numeric_exclusive_min = schema.exclusiveMinimum.is_a?(Numeric)
      has_numeric_exclusive_max = schema.exclusiveMaximum.is_a?(Numeric)
      return [value, nil] unless has_min_or_max || has_numeric_exclusive_min || has_numeric_exclusive_max

      error = bounds_error(value, schema)
      error ? [nil, error] : [value, nil]
    end

    private

      # @return [OpenAPIParser::OpenAPIError, nil]
      def bounds_error(value, schema)
        reference = schema.object_reference

        # 3.1: exclusiveMinimum is a standalone numeric bound.
        if schema.exclusiveMinimum.is_a?(Numeric) && value <= schema.exclusiveMinimum
          return OpenAPIParser::LessThanExclusiveMinimum.new(value, reference)
        end

        if schema.minimum
          # 3.0: exclusiveMinimum is a Boolean modifier on `minimum`.
          if schema.exclusiveMinimum == true && value <= schema.minimum
            return OpenAPIParser::LessThanExclusiveMinimum.new(value, reference)
          elsif value < schema.minimum
            return OpenAPIParser::LessThanMinimum.new(value, reference)
          end
        end

        # 3.1: standalone numeric upper bound, mirror of exclusiveMinimum.
        if schema.exclusiveMaximum.is_a?(Numeric) && value >= schema.exclusiveMaximum
          return OpenAPIParser::MoreThanExclusiveMaximum.new(value, reference)
        end

        if schema.maximum
          if schema.exclusiveMaximum == true && value >= schema.maximum
            return OpenAPIParser::MoreThanExclusiveMaximum.new(value, reference)
          elsif value > schema.maximum
            return OpenAPIParser::MoreThanMaximum.new(value, reference)
          end
        end
        nil
      end
  end
end
