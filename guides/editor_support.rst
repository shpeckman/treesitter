Editor support
==============

``require "treesitter/ide"`` adds what editors and language servers build on
top of parsing and queries:

- ``TreeSitter::FileType.detect(path, content = nil)`` returns the grammar
  name for a file by its name (``Makefile``), extension (``rs``, then
  lowercased; a ``.scm`` file below a ``queries`` directory is ``query``, not
  ``scheme``) or ``#!`` line, and ``.for_language_id(id)`` the one for an LSP
  language id (``shellscript`` → ``bash``, ``typescriptreact`` → ``tsx``;
  ``plaintext`` → ``nil``). ``.register(grammar, extensions:, names:,
  interpreters:, language_ids:)`` adds or overrides entries;
  ``.extensions(grammar)`` and ``.names(grammar)`` list a grammar's extensions
  and file names.
- ``TreeSitter::Folds.rows(query, node, source)`` returns the rows of each
  multi-line ``@fold`` capture (first..last, a node ending at column 0 ends a
  row earlier), outer first.
- ``TreeSitter::Locals.new(query, root, source)`` resolves a locals query:
  ``#symbol(byte | point)`` is the innermost definition or reference there,
  ``#definition(node)`` the ``Definition`` (node, name, kind) it names in the
  innermost enclosing scope that defines it, ``#references(node)`` every
  occurrence resolving to that definition (definitions of one name in one
  scope count as one), ``#definitions(node)`` the names
  visible there, innermost first, and ``#definitions`` every definition in
  text order. Captures ``@local.scope``, ``@local.definition[.kind]``,
  ``@local.reference`` (or the legacy ``@scope``, ``@definition.*``,
  ``@reference``); ``(#set! local.scope-inherits false)`` and ``(#set!
  definition.<kind>.scope parent|global)`` behave as in Neovim.
- ``TreeSitter::Indents.new(query, root, text, convention: :nvim, width: 4,
  tabstop: 8, rows: nil)`` computes ``#indent(row)``: the display width of a
  row's indentation, or ``nil`` to keep it. ``Convention::Nvim`` follows
  nvim-treesitter's ``indent.lua`` (legacy capture names such as ``@indent``
  and ``@branch`` included), ``Convention::Helix`` Helix's
  ``@indent``/``@outdent``/``@align``/``@extend`` rules. *rows* limits the
  query run; ``Indents.window(root, rows)`` widens rows to whole top-level
  nodes for it. ``Indents.new(query, root, source, lines, ...)`` reads an
  editor's own ``Source`` and lines (each may keep its ``"\n"``) instead of
  splitting a string; it does not copy *lines*. ``#display_column(row,
  byte)`` places Helix ``@align`` anchors; override it to measure wide
  characters.

.. code-block:: crystal

   require "treesitter/ide"

   name = TreeSitter::FileType.detect("src/app.json") || return # => "json"
   language = TreeSitter::Language.load(name)
   text = %({"a": [\n  1\n]}\n)
   tree = TreeSitter::Parser.new(language).parse(text)
   folds = TreeSitter::Query.new(language, "[(object) (array)] @fold")
   TreeSitter::Folds.rows(folds, tree.root, text) # => [0..2]
   indents = TreeSitter::Query.new(language, "(array) @indent.begin [\"]\"] @indent.branch")
   TreeSitter::Indents.new(indents, tree.root, text, width: 2).indent(1) # => 2
