# frozen_string_literal: true

# Sums the output of allocsite.rb by where in the migration each allocation would go.
# usage: ruby classify_allocs.rb <allocsite output>...
#
# K  a check for a keyword the schema does not have        stage 1 (decide from the schema)
# L  a string literal (no frozen_string_literal)            stage 1
# C  the call layers: **keyword_args, step lambdas, objects made per validate call   stage 2
# R  the [value, nil] / [nil, err] result pairs             stage 3
# V  the machinery of coerce_value                          depends on the design of coercion
# W  work that the compiled tree does too                   stays
CATEGORY = {
  "all_of_validator.rb:14" => "C", "all_of_validator.rb:16" => "C", "all_of_validator.rb:18" => "C",
  "all_of_validator.rb:20" => "C", "all_of_validator.rb:28 Array" => "R", "all_of_validator.rb:28 String" => "L",
  "array_validator.rb:22" => "K", "array_validator.rb:24" => "V", "array_validator.rb:26" => "C",
  "array_validator.rb:41" => "K", "array_validator.rb:47" => "K", "array_validator.rb:56" => "K",
  "array_validator.rb:69" => "R",
  "base.rb:41" => "C", "base.rb:6" => "C",
  "boolean_validator.rb:16" => "R",
  "enumable.rb:7" => "K", "enumable.rb:8" => "R",
  "if_then_else_validator.rb:13" => "R", "if_then_else_validator.rb:25" => "C",
  "minimum_maximum.rb:10" => "K", "minimum_maximum.rb:13" => "R",
  "multiple_of.rb:9" => "K",
  "nil_validator.rb:10" => "L", "nil_validator.rb:12" => "R",
  "object_validator.rb:105" => "W", "object_validator.rb:114" => "W",
  "object_validator.rb:121" => "C", "object_validator.rb:123" => "C", "object_validator.rb:152" => "C",
  "object_validator.rb:20" => "K", "object_validator.rb:29" => "L", "object_validator.rb:35" => "V",
  "object_validator.rb:44" => "C", "object_validator.rb:46" => "R", "object_validator.rb:49" => "R",
  "object_validator.rb:61" => "W", "object_validator.rb:62" => "W",
  "object_validator.rb:87" => "C", "object_validator.rb:89" => "C",
  "one_of_validator.rb:17" => "V", "one_of_validator.rb:18" => "C", "one_of_validator.rb:22" => "V",
  "one_of_validator.rb:23" => "V", "one_of_validator.rb:24" => "R",
  "properties_number.rb:11" => "R", "properties_number.rb:8" => "K",
  "schema_validator.rb:107" => "W", "schema_validator.rb:117" => "C", "schema_validator.rb:119" => "C",
  "schema_validator.rb:127" => "C", "schema_validator.rb:134" => "C", "schema_validator.rb:135" => "C",
  "schema_validator.rb:154" => "C", "schema_validator.rb:165" => "C", "schema_validator.rb:167" => "C",
  "schema_validator.rb:199" => "R", "schema_validator.rb:208" => "V", "schema_validator.rb:212" => "V",
  "schema_validator.rb:227" => "C", "schema_validator.rb:228" => "C", "schema_validator.rb:233" => "K",
  "schema_validator.rb:246" => "C", "schema_validator.rb:247" => "C", "schema_validator.rb:250" => "C",
  "schema_validator.rb:251" => "C", "schema_validator.rb:253" => "C", "schema_validator.rb:262" => "C",
  "schema_validator.rb:331" => "L", "schema_validator.rb:54" => "C", "schema_validator.rb:83" => "C",
  "schema_validator.rb:94" => "C",
  "string_validator.rb:120" => "L", "string_validator.rb:125" => "W", "string_validator.rb:126" => "R",
  "string_validator.rb:40" => "R", "string_validator.rb:54" => "R", "string_validator.rb:63" => "R",
  "string_validator.rb:72" => "R", "string_validator.rb:76" => "L", "string_validator.rb:78" => "R",
  "string_validator.rb:84" => "L", "string_validator.rb:86" => "R", "string_validator.rb:96" => "K"
}.freeze
# The validator objects made once per validate call (schema_validator.rb:385..425) are C.
ORDER = %w[K L C R V W].freeze

def category(site, klass)
  file_line = site.sub(%r{\Aopenapi_parser/(schema_validator/)?}, "")
  return "C" if file_line.start_with?("schema_validator.rb:") && file_line.split(":").last.to_i.between?(380, 430)

  CATEGORY["#{file_line} #{klass}"] || CATEGORY[file_line] || "?"
end

ARGV.each do |path|
  lines = File.readlines(path)
  header = lines.first.strip
  sums = Hash.new(0)
  unknown = []
  lines.drop(1).each do |l|
    n, site, klass = l.strip.split(/\s+/, 4)
    next unless site

    c = category(site, klass)
    sums[c] += n.to_i
    unknown << site if c == "?"
  end
  total = sums.values.sum
  cells = ORDER.map { |c| format("%s %6d (%2d%%)", c, sums[c], (100.0 * sums[c] / total).round) }
  puts "#{header.split(':').first.ljust(22)} #{cells.join('  ')}"
  puts "  unclassified: #{unknown.uniq.join(', ')}" unless unknown.empty?
end
