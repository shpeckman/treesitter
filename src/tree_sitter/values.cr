# src/tree_sitter/values.cr

module TreeSitter
  # A position in the text: a zero-based row and a byte column within it.
  record Point, row : Int32, column : Int32 do
    include Comparable(Point)

    # Orders points by row, then column.
    def <=>(other : Point) : Int32
      {@row, @column} <=> {other.row, other.column}
    end

    # :nodoc:
    def to_lib : LibTreeSitter::Point
      LibTreeSitter::Point.new(row: @row.to_u32, column: @column.to_u32)
    end

    # :nodoc:
    def self.of(point : LibTreeSitter::Point) : Point
      new(clamp(point.row), clamp(point.column))
    end

    # :nodoc:
    # Unbounded ends (`UINT32_MAX`, as in the default included range) become `Int32::MAX`.
    def self.clamp(value : UInt32) : Int32
      Math.min(value, Int32::MAX.to_u32).to_i
    end
  end

  # One text replacement, given to `Tree#edit` before reparsing: where it starts, where the replaced text ended and
  # where the new text ends, as bytes and as points.
  record Edit, start_byte : Int32, old_end_byte : Int32, new_end_byte : Int32,
    start_point : Point, old_end_point : Point, new_end_point : Point do
    # :nodoc:
    def to_lib : LibTreeSitter::InputEdit
      LibTreeSitter::InputEdit.new(start_byte: @start_byte.to_u32, old_end_byte: @old_end_byte.to_u32,
        new_end_byte: @new_end_byte.to_u32, start_point: @start_point.to_lib, old_end_point: @old_end_point.to_lib,
        new_end_point: @new_end_point.to_lib)
    end
  end

  # A stretch of text as bytes and points: what `Tree#changed_regions` reports and `Parser#included_regions=` takes.
  record Region, start_byte : Int32, end_byte : Int32, start_point : Point, end_point : Point do
    # The byte range.
    def range : Range(Int32, Int32)
      @start_byte...@end_byte
    end

    # :nodoc:
    def to_lib : LibTreeSitter::Range
      LibTreeSitter::Range.new(start_byte: @start_byte.to_u32, end_byte: @end_byte.to_u32,
        start_point: @start_point.to_lib, end_point: @end_point.to_lib)
    end

    # :nodoc:
    def self.of(range : LibTreeSitter::Range) : Region
      new(Point.clamp(range.start_byte), Point.clamp(range.end_byte), Point.of(range.start_point),
        Point.of(range.end_point))
    end
  end
end
