# src/tree_sitter/assertion.cr

module TreeSitter
  # An expectation written in a comment of a query test file: the capture name expected (or, when *negative*,
  # not expected) at *position*, over *length* bytes.
  #
  # A comment holding `<-` asserts the capture at the comment's own column; one holding a run of `^` asserts it
  # under each caret. Either applies to the nearest line above that is not an assertion. A name starting with `!`
  # is negative:
  #
  # ```text
  # def greet(name)
  # # <- keyword
  # #   ^^^^^ function.method
  # #         ^ !variable
  # ```
  record Assertion, position : Point, length : Int32, negative : Bool, expected : String do
    private ARROW = /(?:^|\s)(<-|\^+)\s+(!?)([\w.\-]+)/

    # Whether the assertion requires the capture to be absent.
    def negative? : Bool
      @negative
    end

    # The assertions in the comments of *tree*, parsed from *source*. Comments are nodes whose type contains
    # `comment`.
    def self.parse(tree : Tree, source : String) : Array(Assertion)
      lines = source.lines(chomp: true)
      found = [] of {Int32, Int32, Int32, Bool, String}
      assertion_rows = Set(Int32).new
      tree.root.each_descendant do |node|
        next unless node.type.includes?("comment")
        text = source.byte_slice(node.start_byte, node.end_byte - node.start_byte)
        next unless match = ARROW.match(text)
        row = node.start_point.row
        column = if match[1] == "<-"
                   node.start_point.column
                 else
                   node.start_point.column + match.byte_begin(1)
                 end
        length = match[1] == "<-" ? 1 : match[1].bytesize
        assertion_rows << row
        found << {row, column, length, match[2] == "!", match[3]}
      end
      found.compact_map do |row, column, length, negative, expected|
        target = row - 1
        while target >= 0 && assertion_rows.includes?(target)
          target -= 1
        end
        next nil if target < 0 || target >= lines.size
        Assertion.new(Point.new(target, column), length, negative, expected)
      end
    end

    # The failed *assertions* against the captures of *query* on *tree*: each as `"row:column: expected <name>"`
    # or `"row:column: unexpected <name>"`, with one-based row and column. A capture covers a position when its
    # node spans it.
    def self.check(assertions : Array(Assertion), query : Query, tree : Tree, source : String) : Array(String)
      captures = [] of {Point, Point, String}
      query.each_capture(tree.root, source) do |capture|
        captures << {capture.node.start_point, capture.node.end_point, capture.name}
      end
      assertions.compact_map do |assertion|
        found = (0...assertion.length).all? do |offset|
          point = Point.new(assertion.position.row, assertion.position.column + offset)
          captures.any? { |from, to, name| name == assertion.expected && from <= point && point < to }
        end
        next nil if found != assertion.negative?
        place = "#{assertion.position.row + 1}:#{assertion.position.column + 1}"
        assertion.negative? ? "#{place}: unexpected #{assertion.expected}" : "#{place}: expected #{assertion.expected}"
      end
    end
  end
end
