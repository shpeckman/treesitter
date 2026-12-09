# src/tree_sitter/ide/locals.cr

module TreeSitter
  # Scopes, definitions and references from a locals query (`locals.scm`), resolved the way Neovim resolves them:
  # a reference names the definition of the innermost enclosing scope that defines its name.
  #
  # Captures are `@local.scope`, `@local.definition` (`@local.definition.<kind>`) and `@local.reference`; the legacy
  # `@scope`, `@definition.*` and `@reference` names work too. `(#set! local.scope-inherits false)` on a scope hides
  # the scopes around it; `(#set! definition.<kind>.scope parent)` (or `global`) defines a name in the scope around
  # the enclosing one (or in the document).
  #
  # ```
  # locals = TreeSitter::Locals.new(query, tree.root, text)
  # node = locals.symbol(byte) || return
  # locals.definition(node).try(&.node) # where the name under the cursor is defined
  # locals.references(node)             # every occurrence of it
  # ```
  #
  # The nodes belong to the tree *root* came from and go stale when that tree is edited.
  class Locals
    # A defined name: the captured *node*, its text and the kind after `@local.definition.` (`nil` without one).
    record Definition, node : Node, name : String, kind : String?

    @scopes = {} of Node => Bool
    @definitions = {} of {Node?, String} => Array(Definition)
    @by_node = {} of Node => Definition
    @keys = {} of Node => {Node?, String}
    @references = {} of String => Array(Node)
    @names = {} of Node => String

    # Collects the locals captures of *query* under *root*; *range* limits the run as in `Query#each_capture`.
    def initialize(query : Query, root : Node, source : Source | String, range : QueryRange? = nil)
      text = source.is_a?(String) ? StringSource.new(source) : source
      pending = [] of {Node, String?, String?}
      query.each_capture(root, text, range) do |capture|
        node = capture.node
        name = capture.name
        name = "local.#{name}" unless name.starts_with?("local.")
        if name == "local.scope"
          @scopes[node] = query.properties(capture.pattern, capture.name)["local.scope-inherits"]? != "false"
        elsif name == "local.reference"
          next if @names.has_key?(node)
          @names[node] = word = text.text(node.start_byte, node.end_byte)
          (@references[word] ||= [] of Node) << node
        elsif name == "local.definition" || name.starts_with?("local.definition.")
          kind = name.size > 17 ? name[17..] : nil
          placement = query.properties(capture.pattern, capture.name)["#{name.lchop("local.")}.scope"]?
          pending << {node, kind, placement}
        end
      end
      pending.each do |node, kind, placement|
        word = text.text(node.start_byte, node.end_byte)
        @references[word]?.try &.delete(node)
        @names[node] = word
        scope = scope_of(node)
        case placement
        when "parent" then scope = scope.try { |inner| inner.parent.try { |outer| scope_of(outer) } }
        when "global" then scope = nil
        end
        definition = Definition.new(node, word, kind)
        @by_node[node] = definition
        @keys[node] = {scope, word}
        (@definitions[{scope, word}] ||= [] of Definition) << definition
      end
    end

    # Returns the innermost definition or reference containing byte *byte*, its end included.
    def symbol(byte : Int32) : Node?
      innermost { |node| node.start_byte <= byte <= node.end_byte }
    end

    # Returns the innermost definition or reference containing *point*, its end included.
    def symbol(point : Point) : Node?
      innermost { |node| node.start_point <= point <= node.end_point }
    end

    # Returns the definition *node* names: itself when it is one, else the one its innermost enclosing scope that
    # defines its text sees, or `nil`.
    def definition(node : Node) : Definition?
      @by_node[node]? || @names[node]?.try { |name| resolve(node, name) }
    end

    # Returns every occurrence of the name *node* holds that resolves to the same definition, *node* included, in
    # text order: its definitions and references. Definitions of the name in the same scope count as one, so a
    # redefinition gives the occurrences of every other. An undefined name gives its references that resolve to
    # nothing.
    def references(node : Node) : Array(Node)
      name = @names[node]? || return [node]
      target = canonical(node, name)
      nodes = [] of Node
      if target
        @definitions.each do |(_, word), definitions|
          next unless word == name && definitions.first == target
          definitions.each { |found| nodes << found.node }
        end
      end
      @references[name]?.try &.each { |found| nodes << found if resolve(found, name) == target }
      nodes << node unless nodes.includes?(node)
      nodes.uniq!.sort_by!(&.start_byte)
    end

    # Returns every definition in the document, in text order.
    def definitions : Array(Definition)
      @by_node.values.sort_by! { |definition| {definition.node.start_byte, -definition.node.end_byte} }
    end

    # Returns the definitions visible at *node*, innermost scope first, one per name.
    def definitions(node : Node) : Array(Definition)
      seen = Set(String).new
      result = [] of Definition
      each_scope(node) do |scope|
        @definitions.each do |(owner, name), definitions|
          next unless owner == scope && seen.add?(name)
          result << definitions.first
        end
      end
      result
    end

    private def innermost(& : Node -> Bool) : Node?
      best = nil
      @names.each_key do |node|
        next unless yield node
        best = node if best.nil? || node.start_byte > best.start_byte ||
                       (node.start_byte == best.start_byte && node.end_byte < best.end_byte)
      end
      best
    end

    # The first definition of the scope and name *node* defines, or the one it resolves to.
    private def canonical(node : Node, name : String) : Definition?
      @keys[node]?.try { |key| return @definitions[key].first }
      resolve(node, name)
    end

    private def resolve(node : Node, name : String) : Definition?
      each_scope(node) do |scope|
        @definitions[{scope, name}]?.try { |definitions| return definitions.first }
      end
      nil
    end

    # Yields the scopes enclosing *node*, innermost first, up to one that does not inherit; then `nil` (the document)
    # when every one inherits.
    private def each_scope(node : Node, & : Node? ->) : Nil
      current = scope_of(node)
      while current
        yield current
        return unless @scopes[current]
        current = current.parent.try { |parent| scope_of(parent) }
      end
      yield nil
    end

    private def scope_of(node : Node) : Node?
      current = node
      while current
        return current if @scopes.has_key?(current)
        current = current.parent
      end
    end
  end
end
