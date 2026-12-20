require_relative '../../spec_helper'

# A subclass can override validate_schema with keyword arguments.
RSpec.describe 'a validator that overrides validate_schema with keyword arguments' do
  let(:validator_class) do
    Class.new(OpenAPIParser::SchemaValidator) do
      def validate_schema(value, schema, **keyword_args)
        super
      end
    end
  end
  let(:options) { OpenAPIParser::SchemaValidator::Options.new(coerce_value: true, datetime_coerce_class: DateTime) }
  let(:date_time) { { 'type' => 'string', 'format' => 'date-time' } }

  def validate(definition, value)
    raw = {
      'openapi' => '3.1.0',
      'info' => { 'title' => 'test', 'version' => '1.0' },
      'paths' => {},
      'components' => { 'schemas' => { 'Integer' => { 'type' => 'integer' }, 'Target' => definition } },
    }
    root = OpenAPIParser.parse(raw, strict_reference_validation: true)
    validator_class.validate(value, root.components.schemas['Target'], options)
  end

  it 'validates a schema without allOf or $ref' do
    expect(validate({ 'type' => 'object', 'properties' => { 'a' => { 'type' => 'integer' } } }, { 'a' => '1' })).to eq({ 'a' => 1 })
  end

  it 'validates allOf members' do
    expect(validate({ 'allOf' => [{ 'type' => 'integer' }, { 'minimum' => 1 }] }, '1')).to eq 1
  end

  it 'validates $ref and the keywords next to it' do
    expect(validate({ '$ref' => '#/components/schemas/Integer', 'minimum' => 1 }, '1')).to eq 1
  end

  it 'validates a schema with unevaluatedProperties' do
    expect(validate({ 'properties' => { 'a' => { 'type' => 'integer' } }, 'unevaluatedProperties' => false }, { 'a' => '1' })).to eq({ 'a' => 1 })
  end

  it 'validates $ref with unevaluatedProperties next to it' do
    expect(validate({ '$ref' => '#/components/schemas/Integer', 'unevaluatedProperties' => false }, '1')).to eq 1
  end

  it 'validates a date that another schema coerced' do
    member = { 'properties' => { 'at' => date_time } }
    expect(validate({ 'allOf' => [member, member] }, { 'at' => '2026-11-05T00:00:00Z' })).to eq({ 'at' => DateTime.rfc3339('2026-11-05T00:00:00Z') })
  end
end
