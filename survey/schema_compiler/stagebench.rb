# frozen_string_literal: true

# One round of SchemaValidator on docs A to D, with coerce_value off and on.
# Prints "<doc> <coerce> <ms> <allocs>" per line: best of 5 sets of 50 validations
# of 200 records, and the allocations of one validation.
# Run it alternately with two lib directories to compare them:
#   ruby [--yjit] -I<lib> stagebench.rb
require "openapi_parser"
require_relative "docs"

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

%w[a b c d].each do |name|
  schema, values = send("doc_#{name}")
  [false, true].each do |coerce|
    opts = OpenAPIParser::SchemaValidator::Options.new(coerce_value: coerce)
    run = -> { OpenAPIParser::SchemaValidator.validate(values, schema, opts) }
    5.times { run.call }
    GC.start
    a0 = GC.stat(:total_allocated_objects)
    run.call
    allocs = GC.stat(:total_allocated_objects) - a0
    ms = 5.times.map { t0 = now; 50.times { run.call }; now - t0 }.min * 1000
    puts format("%s %s %.1f %d", name, coerce ? "on" : "off", ms, allocs)
  end
end

# Many small validations: every suite test that suite.rb compares, once per run.
# Shows the cost of each validate call, which the big arrays above hide.
if ENV["JSON_SCHEMA_TEST_SUITE"]
  require_relative "compiler"
  require_relative "suite_cases"
  cases, = SuiteCases.load
  opts = OpenAPIParser::SchemaValidator::Options.new
  run = lambda do
    cases.each do |target, _, data|
      OpenAPIParser::SchemaValidator.validate(data, target, opts)
    rescue OpenAPIParser::OpenAPIError
      nil
    end
  end
  5.times { run.call }
  GC.start
  a0 = GC.stat(:total_allocated_objects)
  run.call
  allocs = GC.stat(:total_allocated_objects) - a0
  ms = 5.times.map { t0 = now; 10.times { run.call }; now - t0 }.min * 1000
  puts format("suite off %.1f %d", ms, allocs)
end
