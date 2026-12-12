# frozen_string_literal: true

# Where does SchemaValidator allocate? Counts the objects of one validation
# by the source line that allocated them.
# usage: ruby -I../../lib allocsite.rb <doc a|b|c|d> [coerce] [top N]
require "objspace"
require "openapi_parser"
require_relative "docs"

name = ARGV[0] || "a"
coerce = ARGV[1] == "coerce"
top = Integer(ARGV[2] || 30)

schema, values = send("doc_#{name}")
opts = OpenAPIParser::SchemaValidator::Options.new(coerce_value: coerce)
# A fresh copy each time, in case coercion changes the values.
fresh = -> { Marshal.load(Marshal.dump(values)) }
3.times { OpenAPIParser::SchemaValidator.validate(fresh.(), schema, opts) }

input = fresh.()
GC.start
GC.disable
total_before = GC.stat(:total_allocated_objects)
ObjectSpace.trace_object_allocations_start
OpenAPIParser::SchemaValidator.validate(input, schema, opts)
ObjectSpace.trace_object_allocations_stop
total = GC.stat(:total_allocated_objects) - total_before

lib = File.expand_path("../../lib", __dir__)
counts = Hash.new(0)
ObjectSpace.each_object do |o|
  file = ObjectSpace.allocation_sourcefile(o) or next
  next unless file.start_with?(lib)

  counts[[file.delete_prefix("#{lib}/"), ObjectSpace.allocation_sourceline(o), o.class]] += 1
end
ObjectSpace.trace_object_allocations_clear
GC.enable

in_lib = counts.values.sum
puts "doc #{name} coerce=#{coerce}: #{total} allocations, #{in_lib} from lib/"
lines = Hash.new { |h, f| h[f] = File.readlines(File.join(lib, f)) }
counts.sort_by { -_2 }.first(top).each do |(file, line, klass), n|
  src = lines[file][line - 1].strip
  puts format("%6d  %-48s %-8s %s", n, "#{file}:#{line}", klass, src[0, 90])
end
