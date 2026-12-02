# src/tree_sitter/allocator.cr

module TreeSitter
  # The four functions the runtime allocates and frees its memory with, for `TreeSitter.allocator=`: to count or
  # limit what parsers, trees and queries use.
  #
  # Each proc is called from C, so it must be a plain function: it may use constants and class variables but no
  # local variables. It must not raise and must not return a null pointer; abort when memory runs out.
  #
  # ```
  # module Usage
  #   class_property calls = 0
  # end
  #
  # TreeSitter.allocator = TreeSitter::Allocator.new(
  #   malloc: ->(size : LibC::SizeT) { Usage.calls += 1; LibC.malloc(size) },
  #   calloc: ->(count : LibC::SizeT, size : LibC::SizeT) {
  #     Usage.calls += 1
  #     LibC.malloc(count * size).tap(&.as(UInt8*).clear(count * size))
  #   },
  #   realloc: ->(pointer : Void*, size : LibC::SizeT) { LibC.realloc(pointer, size) },
  #   free: ->(pointer : Void*) { LibC.free(pointer) })
  # ```
  struct Allocator
    getter malloc : Proc(LibC::SizeT, Void*)
    getter calloc : Proc(LibC::SizeT, LibC::SizeT, Void*)
    getter realloc : Proc(Void*, LibC::SizeT, Void*)
    getter free : Proc(Void*, Nil)

    # Raises `ArgumentError` when a proc is a closure.
    def initialize(@malloc : Proc(LibC::SizeT, Void*), @calloc : Proc(LibC::SizeT, LibC::SizeT, Void*),
                   @realloc : Proc(Void*, LibC::SizeT, Void*), @free : Proc(Void*, Nil))
      if @malloc.closure? || @calloc.closure? || @realloc.closure? || @free.closure?
        raise ArgumentError.new("allocator procs must not be closures")
      end
    end
  end

  @@allocator : Allocator? = nil
  @@allocated = false

  # The allocator set with `.allocator=`, `nil` for the C library's `malloc` family.
  def self.allocator : Allocator?
    @@allocator
  end

  # Makes the runtime allocate with *allocator*, or with the C library's `malloc` family when `nil`. Raises `Error`
  # once a `Parser`, `Query` or `TreeCursor` exists or `Language#valid_symbols` has run, as memory allocated by one
  # allocator must not be freed by another: set it first thing in the program.
  def self.allocator=(allocator : Allocator?) : Allocator?
    raise Error.new("the allocator must be set before the runtime allocates memory") if @@allocated
    if allocator
      LibTreeSitter.ts_set_allocator(allocator.malloc.pointer, allocator.calloc.pointer, allocator.realloc.pointer,
        allocator.free.pointer)
    else
      null = Pointer(Void).null
      LibTreeSitter.ts_set_allocator(null, null, null, null)
    end
    @@allocator = allocator
  end

  # :nodoc:
  # Records that the runtime allocated memory, which fixes the allocator; called before each allocating call.
  def self.allocating : Nil
    @@allocated = true
  end
end
