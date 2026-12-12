# frozen_string_literal: true

# The suite tests that suite.rb compares: [parsed schema, compiled node, data] for each test.
# Skips the same groups as suite.rb, and tests whose data makes either validator crash.
require "json"

module SuiteCases
  TESTS = File.join(ENV.fetch("JSON_SCHEMA_TEST_SUITE") { abort "set JSON_SCHEMA_TEST_SUITE to a JSON-Schema-Test-Suite checkout" }, "tests", "draft2020-12")
  TARGET_POINTER = "#/components/schemas/Target"

  def self.rewrite_root_refs(v)
    case v
    when Hash
      v.to_h do |k, x|
        if %w[$ref $dynamicRef].include?(k) && x.is_a?(String) && x.start_with?("#") && !x.start_with?("#/components/")
          [k, x == "#" ? TARGET_POINTER : (x.start_with?("#/") ? TARGET_POINTER + x[1..] : x)]
        elsif %w[enum const].include?(k)
          [k, x]
        else
          [k, rewrite_root_refs(x)]
        end
      end
    when Array then v.map { rewrite_root_refs(_1) }
    else v
    end
  end

  # @return [Array(Array, Float)] the cases and the total compile time in ms
  def self.load
    opts = OpenAPIParser::SchemaValidator::Options.new
    cases = []
    compile_s = 0.0
    Dir[File.join(TESTS, "*.json")].sort.each do |file|
      JSON.parse(File.read(file)).each do |group|
        doc = { "openapi" => "3.1.0", "info" => { "title" => "t", "version" => "1" }, "paths" => {},
                "components" => { "schemas" => { "Target" => rewrite_root_refs(group["schema"]) } } }
        target = begin
          OpenAPIParser.parse(doc, strict_reference_validation: false).components.schemas["Target"]
        rescue StandardError
          next
        end
        t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        node = begin
          OAPCompile::Compiler.new.compile(target)
        rescue OAPCompile::Unsupported
          next
        end
        compile_s += Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
        group["tests"].each do |t|
          data = t["data"]
          begin
            OpenAPIParser::SchemaValidator.validate(data, target, opts)
          rescue OpenAPIParser::OpenAPIError
            nil
          end
          node.call(data)
          cases << [target, node, data]
        rescue StandardError, SystemStackError
          next
        end
      end
    end
    [cases, compile_s * 1000]
  end
end
