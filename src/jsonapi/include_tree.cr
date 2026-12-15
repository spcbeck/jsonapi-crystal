module JSONAPI
  module Resource
  end

  # :nodoc:
  class IncludeTree
    EMPTY = new

    def initialize
      @children = Hash(String, IncludeTree).new
    end

    def self.parse(paths : Enumerable(String)?) : IncludeTree
      return EMPTY if paths.nil? || paths.empty?

      tree = new
      paths.each do |path|
        current = tree
        path.split('.') do |segment|
          trimmed = segment.strip
          next if trimmed.empty?
          current = current.child_or_create(trimmed)
        end
      end

      tree.empty? ? EMPTY : tree
    end

    def includes?(name : String) : Bool
      @children.has_key?(name)
    end

    def subtree(name : String) : IncludeTree
      @children[name]? || EMPTY
    end

    def empty? : Bool
      @children.empty?
    end

    protected def child_or_create(name : String) : IncludeTree
      @children[name] ||= IncludeTree.new
    end
  end

  # :nodoc:
  class IncludeCollector
    private alias IdentityKey = {String, String, Bool}
    private alias TraversalKey = {String, String, Bool, UInt64}
    private record PendingInclude, resource : Resource, tree : IncludeTree

    def initialize
      @seen = Set(IdentityKey).new(initial_capacity: 32)
      @queue = Array(PendingInclude).new(16)
      @cursor = 0
      @traversed = nil.as(Set(TraversalKey)?)
    end

    # Marks a primary document resource as already present in `data` so it is not duplicated in `included`.
    def mark_primary(resource : Resource) : Nil
      mark_primary(
        resource.jsonapi_type,
        resource.jsonapi_id,
        resource.jsonapi_includable?,
        resource.jsonapi_lid,
      )
    end

    # :ditto:
    def mark_primary(
      type : String,
      id : String,
      includable : Bool = true,
      lid : String? = nil,
    ) : Nil
      return unless includable
      @seen.add?(identity_key(type, id, lid))
    end

    # Queues `resource` for serialization inside `included` if not already emitted/seen.
    def enqueue(resource : Resource, subtree : IncludeTree) : Nil
      return unless resource.jsonapi_includable?
      key = identity_key(resource.jsonapi_type, resource.jsonapi_id, resource.jsonapi_lid)
      if @seen.add?(key)
        record_traversal(key, subtree) unless subtree.empty?
        @queue << PendingInclude.new(resource, subtree)
      elsif !subtree.empty? && record_traversal(key, subtree)
        resource.enqueue_jsonapi_includes(subtree, self)
      end
    end

    private def identity_key(type : String, id : String, lid : String?) : IdentityKey
      if !id.empty?
        {type, id, false}
      elsif lid && !lid.empty?
        {type, lid, true}
      else
        {type, "", false}
      end
    end

    private def record_traversal(key : IdentityKey, subtree : IncludeTree) : Bool
      traversed = (@traversed ||= Set(TraversalKey).new)
      traversed.add?({key[0], key[1], key[2], subtree.object_id})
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
      @cursor >= @queue.size
    end

    def drain(& : Resource, IncludeTree ->) : Nil
      while @cursor < @queue.size
        item = @queue.unsafe_fetch(@cursor)
        @cursor += 1
        yield item.resource, item.tree
      end
    end
  end
end
