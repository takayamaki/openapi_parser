# frozen_string_literal: true

# Checks that the compiled tree gives the same result as the current validator:
# pass or fail, and on fail the same error class and message.
# usage: ruby -I<openapi_parser lib> equiv.rb [random cases]
require "openapi_parser"
require_relative "compiler"
require_relative "docs"

OPTS = OpenAPIParser::SchemaValidator::Options.new

def current(value, schema)
  OpenAPIParser::SchemaValidator.validate(value, schema, OPTS)
  nil
rescue OpenAPIParser::OpenAPIError => e
  e
end

def same?(a, b) = a.nil? ? b.nil? : (b && a.class == b.class && a.message == b.message)

def deep_dup(v) = Marshal.load(Marshal.dump(v))

# Paths to every node in a value, as arrays of keys and indexes.
def paths(v, prefix = [], acc = [])
  acc << prefix
  case v
  when Hash then v.each { |k, x| paths(x, prefix + [k], acc) }
  when Array then v.each_with_index { |x, i| paths(x, prefix + [i], acc) }
  end
  acc
end

def set_at(root, path, new_value)
  return new_value if path.empty?

  parent = path[0..-2].inject(root) { |node, key| node[key] }
  parent[path.last] = new_value
  root
end

def delete_at(root, path)
  parent = path[0..-2].inject(root) { |node, key| node[key] }
  parent.is_a?(Hash) ? parent.delete(path.last) : parent.delete_at(path.last)
  root
end

POOL = [nil, true, false, 0, -1, 1.0, 1.5, "", "x", "cat", "dog", "100-0001", "u@example.com",
        "2026-12-01T10:00:00Z", "member", "a" * 60, [], ["a"], [1], {}, { "kind" => "cat" },
        { "kind" => "dog", "bark" => true }, { "city" => "Tokyo" }, { "login" => 1 }].freeze

results = Hash.new(0)
mismatches = []
docs = { "a" => doc_a, "b" => doc_b }
rng = Random.new(20261212)
random_cases = Integer(ARGV[0] || 3000)

docs.each do |name, (schema, values)|
  compiled = OAPCompile::Compiler.new.compile(schema)
  sample = values.first(4)
  cases = [values]
  sample.each do |record|
    paths(record).each do |path|
      next if path.empty?

      cases << [delete_at(deep_dup(record), path)]
      POOL.each { |x| cases << [set_at(deep_dup(record), path, deep_dup(x))] }
      cases << [set_at(deep_dup(record), path + ["extra"], 1)] if path.inject(record) { |n, k| n[k] }.is_a?(Hash)
    end
  end
  random_cases.times do
    record = deep_dup(sample.sample(random: rng))
    rng.rand(1..3).times do
      ps = paths(record).reject(&:empty?)
      path = ps.sample(random: rng)
      record = rng.rand < 0.2 ? delete_at(record, path) : set_at(record, path, deep_dup(POOL.sample(random: rng)))
    end
    cases << [record]
  end

  cases.each do |value|
    want = current(deep_dup(value), schema)
    got = compiled.call(value)
    if same?(want, got)
      results[[name, want ? :fail : :pass]] += 1
    else
      mismatches << [name, value, want && "#{want.class}: #{want.message}", got && "#{got.class}: #{got.message}"]
    end
  end
end

results.sort.each { |(name, kind), n| puts "doc #{name} #{kind}: #{n}" }
puts "mismatches: #{mismatches.size}"
mismatches.first(10).each do |name, value, want, got|
  puts "--- doc #{name}\n  value: #{value.inspect[0, 300]}\n  current:  #{want.inspect}\n  compiled: #{got.inspect}"
end
