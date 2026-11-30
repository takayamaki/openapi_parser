class OpenAPIParser::SchemaValidator
  # 3.1: the properties and items that the keywords of a schema evaluated,
  # for `unevaluatedProperties` and `unevaluatedItems`.
  # One is made for each schema applied to a value. A schema applied to the
  # same value, like an `allOf` member, adds its own when it passes.
  # The Sets are made only when something is added, because most schemas
  # never need them.
  class Evaluated
    EMPTY = Set.new.freeze


    def initialize
      @properties = nil
      @items = nil
      @all_items = false
    end

    def properties
      @properties || EMPTY
    end

    def items
      @items || EMPTY
    end

    def add_property(name)
      (@properties ||= Set.new) << name
    end

    def add_item(index)
      (@items ||= Set.new) << index
    end

    def add_all_items
      @all_items = true
    end

    def property?(name)
      !@properties.nil? && @properties.include?(name)
    end

    def item?(index)
      @all_items || (!@items.nil? && @items.include?(index))
    end

    def all_items?
      @all_items
    end

    # @param [Evaluated] other
    def merge!(other)
      (@properties ||= Set.new).merge(other.properties) unless other.properties.empty?
      (@items ||= Set.new).merge(other.items) unless other.items.empty?
      @all_items ||= other.all_items?
      self
    end
  end
end
