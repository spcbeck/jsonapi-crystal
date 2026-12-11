module JSONAPI
  module Resource
  end

  # Tree representation of JSON:API `include` paths (e.g. `author`, `comments.author`)
  # used to drive nested compound document serialization.
  class IncludeTree
    def initialize
      @children = Hash(String, IncludeTree).new
    end

    def self.parse(paths : Enumerable(String)?) : IncludeTree
      tree = new
      return tree if paths.nil?

      paths.each do |path|
        current = tree
        path.split('.') do |segment|
          trimmed = segment.strip
          next if trimmed.empty?
          current = current.child_or_create(trimmed)
        end
      end

      tree
    end

    def includes?(name : String) : Bool
      @children.has_key?(name)
    end

    def subtree(name : String) : IncludeTree
      @children[name]? || IncludeTree.new
    end

    def empty? : Bool
      @children.empty?
    end

    protected def child_or_create(name : String) : IncludeTree
      @children[name] ||= IncludeTree.new
    end
  end

  # Deduplicates compound-document included resources by `{type, id}` and guards against cycles.
  class IncludeCollector
    private record PendingInclude, resource : Resource, tree : IncludeTree

    def initialize
      @seen = Set({String, String}).new
      @queue = Deque(PendingInclude).new
    end

    # Marks a primary document resource as already present in `data` so it is not duplicated in `included`.
    def mark_primary(resource : Resource) : Nil
      return unless resource.jsonapi_includable?
      @seen << {resource.jsonapi_type, resource.jsonapi_id}
    end

    # Queues `resource` for serialization inside `included` if not already emitted/seen.
    def enqueue(resource : Resource, subtree : IncludeTree) : Nil
      return unless resource.jsonapi_includable?
      key = {resource.jsonapi_type, resource.jsonapi_id}
      return if @seen.includes?(key)

      @seen << key
      @queue << PendingInclude.new(resource, subtree)
    end

    def enqueue_target(value : Nil, subtree : IncludeTree) : Nil
    end

    def enqueue_target(value : Resource, subtree : IncludeTree) : Nil
      enqueue(value, subtree)
    end

    def enqueue_target(value : Enumerable, subtree : IncludeTree) : Nil
      value.each { |item| enqueue_target(item, subtree) }
    end

    def enqueue_target(value, subtree : IncludeTree) : Nil
      enqueue_target(value.data, subtree) if value.responds_to?(:data)
    end

    def empty? : Bool
      @queue.empty?
    end

    def drain(& : Resource, IncludeTree ->) : Nil
      while item = @queue.shift?
        yield item.resource, item.tree
      end
    end
  end
end
