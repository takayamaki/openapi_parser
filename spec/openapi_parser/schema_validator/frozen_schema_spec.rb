require_relative '../../spec_helper'

# An application can freeze a document after parsing it, for example with
# Ractor.make_shareable. Validation must not write to the schemas.
RSpec.describe 'validation with frozen schemas' do
  def schema(definition, version: '3.1.0')
    raw = {
      'openapi' => version,
      'info' => { 'title' => 'test', 'version' => '1.0' },
      'paths' => {},
      'components' => { 'schemas' => { 'Integer' => { 'type' => 'integer' }, 'Target' => definition } },
    }
    root = OpenAPIParser.parse(raw, strict_reference_validation: true)
    target = root.components.schemas['Target']
    target.freeze
  end

  let(:options) { OpenAPIParser::SchemaValidator::Options.new(coerce_value: true) }
  let(:reference) { { '$ref' => '#/components/schemas/Integer' } }

  it 'checks the allOf members with type first' do
    target = schema({ 'allOf' => [{ 'enum' => [3] }, reference] })
    expect(OpenAPIParser::SchemaValidator.validate('3', target, options)).to eq 3
  end

  it 'checks the allOf members with type first in 3.0' do
    target = schema({ 'allOf' => [{ 'enum' => [3] }, reference] }, version: '3.0.3')
    expect(OpenAPIParser::SchemaValidator.validate('3', target, options)).to eq 3
  end

  it 'checks the pattern of a string' do
    target = schema({ 'type' => 'string', 'pattern' => '^a' })
    expect(OpenAPIParser::SchemaValidator.validate('ab', target, options)).to eq 'ab'
    expect { OpenAPIParser::SchemaValidator.validate('b', target, options) }.to raise_error(OpenAPIParser::InvalidPattern)
  end

  it 'checks the schema with type first for $ref and the keywords next to it' do
    target = schema(reference.merge('enum' => [3]))
    expect(OpenAPIParser::SchemaValidator.validate('3', target, options)).to eq 3
  end
end
