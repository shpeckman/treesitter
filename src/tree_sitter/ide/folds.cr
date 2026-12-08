# src/tree_sitter/ide/folds.cr

module TreeSitter
  # Foldable line ranges from a folds query (`folds.scm`).
  module Folds
    # Returns the rows each `@fold` capture of *query* under *node* spans, first row to last row inclusive, sorted by
    # first row then longest first. Captures on one row are left out; a node ending at column 0 ends on the row
    # before.
    #
    # *range* limits the run as in `Query#each_capture`.
    def self.rows(query : Query, node : Node, source : Source | String, range : QueryRange? = nil) : Array(Range(Int32, Int32))
      rows = Set(Range(Int32, Int32)).new
      query.each_capture(node, source, range) do |capture|
        next unless capture.name == "fold"
        first = capture.node.start_point.row
        stop = capture.node.end_point
        last = stop.column.zero? ? stop.row - 1 : stop.row
        rows << (first..last) if last > first
      end
      rows.to_a.sort! { |a, b| {a.begin, b.end} <=> {b.begin, a.end} }
    end
  end
end
