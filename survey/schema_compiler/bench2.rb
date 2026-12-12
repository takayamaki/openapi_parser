# frozen_string_literal: true

# usage: ruby [--yjit] -I<openapi_parser lib> bench2.rb
# docs A, B, C from docs.rb, D below; 200 records x 50 runs, best of 5 sets,
# median of 5 alternating rounds. Then the suite tests that both validators compare on.
require "json"
require "openapi_parser"
require_relative "compiler"
require_relative "docs"

OPTS = OpenAPIParser::SchemaValidator::Options.new


def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def allocs
  GC.start
  a0 = GC.stat(:total_allocated_objects)
  yield
  GC.stat(:total_allocated_objects) - a0
end

def best_ms(runs) = (5.times.map { t0 = now; runs.times { yield }; now - t0 }.min * 1000).round(1)

def median(xs) = xs.sort[xs.size / 2]

def compare(label, runs, run_current, run_compiled, compile_ms)
  3.times { run_current.call; run_compiled.call }
  cur = []
  com = []
  5.times do
    cur << best_ms(runs) { run_current.call }
    com << best_ms(runs) { run_compiled.call }
  end
  puts format("%-6s current %7.1f ms %7d allocs | compiled %7.1f ms %7d allocs | x%.1f | compile %.2f ms",
              label, median(cur), allocs(&run_current), median(com), allocs(&run_compiled), median(cur) / median(com), compile_ms)
end

puts "yjit=#{defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled?}"
%w[a b c d].each do |name|
  schema, values = send("doc_#{name}")
  t0 = now
  compiled = OAPCompile::Compiler.new.compile(schema)
  compile_ms = (now - t0) * 1000
  OpenAPIParser::SchemaValidator.validate(values, schema, OPTS) # raises if the data is invalid
  compare("doc #{name}", 50,
          -> { OpenAPIParser::SchemaValidator.validate(values, schema, OPTS) },
          -> { raise "unexpected error" if compiled.call(values) },
          compile_ms)
end

# The suite: every compared test, once per run. Invalid data is part of it.
load_suite = lambda do
  require_relative "suite_cases"
  SuiteCases.load
end
cases, compile_ms = load_suite.call
compare("suite", 5,
        -> { cases.each { |target, _, data| begin; OpenAPIParser::SchemaValidator.validate(data, target, OPTS); rescue OpenAPIParser::OpenAPIError; end } },
        -> { cases.each { |_, node, data| node.call(data) } },
        compile_ms)
puts "suite cases: #{cases.size}"
