# frozen_string_literal: true

# Runs the JSON Schema Test Suite (draft2020-12, without optional/) through
# the current validator and the compiled tree, and compares the two.
# usage: ruby -I<openapi_parser lib> suite.rb > suite.out
require "json"
require "timeout"
require "openapi_parser"
require_relative "compiler"

TESTS = File.join(ENV.fetch("JSON_SCHEMA_TEST_SUITE") { abort "set JSON_SCHEMA_TEST_SUITE to a JSON-Schema-Test-Suite checkout" }, "tests", "draft2020-12")
OPTS = OpenAPIParser::SchemaValidator::Options.new

def copy(v) = JSON.parse(JSON.generate(v), max_nesting: false)

# The schema sits at #/components/schemas/Target, so a "#..." reference is moved
# under it, so that it points into the schema and not into the wrapping document.
# Both validators get the same rewritten schema. enum and const are left as they are.
TARGET_POINTER = "#/components/schemas/Target"
def rewrite_root_refs(v)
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
REWRITE = ENV["REWRITE_ROOT_REFS"] != "0"

# @return [Array(Symbol, String)] :valid / :invalid with the error, or :crash
def outcome
  err = Timeout.timeout(5) { yield }
  err ? [:invalid, "#{err.class.name.split('::').last}: #{err.message}"] : [:valid, ""]
rescue OpenAPIParser::OpenAPIError => e
  [:invalid, "#{e.class.name.split('::').last}: #{e.message}"]
rescue Exception => e # rubocop:disable Lint/RescueException
  raise if e.is_a?(Interrupt)

  [:crash, "#{e.class}: #{e.message[0, 120]}"]
end

counts = Hash.new(0)
skipped = Hash.new(0)
mismatches = []

Dir[File.join(TESTS, "*.json")].sort.each do |file|
  JSON.parse(File.read(file)).each do |group|
    doc = { "openapi" => "3.1.0", "info" => { "title" => "t", "version" => "1" }, "paths" => {},
            "components" => { "schemas" => { "Target" => REWRITE ? rewrite_root_refs(copy(group["schema"])) : copy(group["schema"]) } } }
    target = begin
      OpenAPIParser.parse(doc, strict_reference_validation: false).components.schemas["Target"]
    rescue StandardError
      skipped["parse error"] += group["tests"].size
      next
    end
    compiled = begin
      OAPCompile::Compiler.new.compile(target)
    rescue OAPCompile::Unsupported => e
      skipped["unsupported: #{e.message.split(': ', 2).last}"] += group["tests"].size
      next
    end

    group["tests"].each do |t|
      cur = outcome { OpenAPIParser::SchemaValidator.validate(copy(t["data"]), target, OPTS); nil }
      com = outcome { compiled.call(copy(t["data"])) }
      expected = t["valid"] ? :valid : :invalid
      counts[[:current, cur[0] == expected]] += 1
      counts[[:compiled, com[0] == expected]] += 1
      if cur == com
        counts[:same] += 1
      else
        mismatches << [File.basename(file), group["description"], t["description"], expected, cur, com]
      end
    end
  end
end

puts "compared tests: #{counts[:same] + mismatches.size}"
puts "  same result (class and message): #{counts[:same]}"
puts "  different: #{mismatches.size}"
puts "agrees with the suite: current #{counts[[:current, true]]}, compiled #{counts[[:compiled, true]]}"
puts "skipped tests by reason:"
skipped.sort_by { -_2 }.each { |reason, n| puts "  #{n}\t#{reason}" }
puts "mismatches:"
mismatches.each do |file, g, t, expected, cur, com|
  puts "--- #{file} / #{g} / #{t} (suite: #{expected})"
  puts "  current:  #{cur[0]} #{cur[1][0, 200]}"
  puts "  compiled: #{com[0]} #{com[1][0, 200]}"
end
