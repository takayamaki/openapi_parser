require_relative '../../spec_helper'

# The check of the object itself is skipped when a schema only has composition
# keywords. Any keyword that checks an object must turn it on again.
RSpec.describe 'keywords for an object next to allOf' do
  def validate(keywords, value, version: '3.1.0')
    raw = {
      'openapi' => version,
      'info' => { 'title' => 'test', 'version' => '1.0' },
      'paths' => {},
      'components' => { 'schemas' => { 'Target' => { 'allOf' => [{ 'properties' => { 'a' => {} } }] }.merge(keywords) } },
    }
    root = OpenAPIParser.parse(raw, strict_reference_validation: true)
    OpenAPIParser::SchemaValidator.validate(value, root.components.schemas['Target'], OpenAPIParser::SchemaValidator::Options.new)
  end

  it 'accepts an object when there are only annotations' do
    expect(validate({ 'title' => 't', 'description' => 'd' }, { 'a' => 1 })).to eq({ 'a' => 1 })
  end

  {
    'type' => 'string',
    'enum' => [{ 'a' => 2 }],
    'required' => ['b'],
    'properties' => { 'a' => { 'type' => 'string' } },
    'patternProperties' => { '^a' => { 'type' => 'string' } },
    'additionalProperties' => false,
    'propertyNames' => { 'pattern' => '^b' },
    'minProperties' => 2,
    'maxProperties' => 0,
    'dependentRequired' => { 'a' => ['b'] },
    'dependentSchemas' => { 'a' => { 'required' => ['b'] } },
    'const' => { 'a' => 2 },
    'not' => { 'required' => ['a'] },
  }.each do |keyword, value|
    it "checks #{keyword}" do
      expect { validate({ keyword => value }, { 'a' => 1 }) }.to raise_error(OpenAPIParser::OpenAPIError)
    end
  end

  it 'checks the keywords next to allOf in 3.0 too' do
    expect { validate({ 'required' => ['b'] }, { 'a' => 1 }, version: '3.0.3') }.to raise_error(OpenAPIParser::NotExistRequiredKey)
  end
end
