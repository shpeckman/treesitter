Highlighting and tags
=====================

.. contents::
   :local:

Highlighting
------------

A ``HighlightConfiguration`` compiles a language's ``highlights.scm``, and
optionally ``injections.scm`` and ``locals.scm``. ``configure(names)`` maps
capture names to the highlight names a theme knows: a capture takes the name
with the most dot-separated parts all found in it (``@function.builtin`` takes
``function.builtin`` if given, else ``function``). ``Highlighter#highlight``
returns balanced ``Start``, ``Text`` (bytes) and ``End`` events covering the
whole text:

.. code-block:: crystal

   config = TreeSitter::HighlightConfiguration.new(json, highlights, injections, locals)
   config.configure(%w(string number keyword))

   TreeSitter::Highlighter.new.highlight(config, text) { |name| configs[name]? }.each do |event|
     case event
     in TreeSitter::Highlighter::Start then io << %(<span class="#{config.highlight_names[event.highlight]}">)
     in TreeSitter::Highlighter::Text  then HTML.escape(text.byte_slice(event.start_byte, event.end_byte - event.start_byte), io)
     in TreeSitter::Highlighter::End   then io << "</span>"
     end
   end

A node takes the highlight of the pattern with the highest ``priority`` that
captures it (``(#set! priority 110)``; ``Highlighter::DEFAULT_PRIORITY``, 100,
without one), the last such pattern on a tie, as in Neovim; captures starting with ``_``
are ignored. The ``conceal`` and ``url`` properties of that pattern come with
its ``Start`` event: ``start.conceal`` is the text to show instead (``""``
hides it), ``start.url`` the link, from ``(#set! url "…")`` or, with ``(#set!
@label url @target)``, the text of the ``@target`` capture.

Locals: ``@local.scope`` opens a scope (``(#set! local.scope-inherits false)``
hides the enclosing ones), ``@local.definition`` defines a name and
``@local.reference`` refers to one; a reference takes the highlight of its
definition, and ``(#is? local)`` / ``(#is-not? local)`` restrict a pattern to
nodes that are or are not local: definitions and references that resolve to a
definition.

Injections: ``@injection.content`` marks embedded text and
``@injection.language`` (or ``(#set! injection.language "x")``) names its
language, which the block maps to a configuration (``nil`` skips it).
``injection.include-children`` keeps the content's children,
``injection.combined`` parses all matches of the pattern as one document,
``injection.self`` uses the current language and ``injection.parent`` the
enclosing one. ``(#offset! @injection.content start_row start_column end_row
end_column)`` moves the start and end of the injected text by those rows and
columns, as in Neovim (``(#offset! @injection.content 0 3 0 0)`` skips a ``##
`` comment marker). Injections nest up to ``Highlighter::MAX_DEPTH`` deep.

Tags
----

.. code-block:: crystal

   config = TreeSitter::TagsConfiguration.new(language, tags_scm, locals_scm)
   config.tags(text).each do |tag|
     tag.kind           # "function" for @definition.function
     tag.definition?    # false for @reference.*
     tag.name           # text of @name
     tag.range, tag.name_range, tag.start_point, tag.end_point
     tag.docs           # text of @doc, or nil
   end

A pattern without ``@name``, as in Helix's tags queries, tags the name itself:
the tagged node is the name. Aider's queries capture the name as
``@name.definition.<kind>`` or ``@name.reference.<kind>``, which also gives the
kind; the tagged node is then the pattern's ``@definition.<kind>`` or
``@reference.<kind>``, else the name. ``(#select-adjacent! @doc @name)`` keeps
the ``@doc`` nodes on the lines right above the name, ``(#strip! @doc "^#\\s*")``
removes the regex's matches from the documentation and
``(#strip! @name "^\\.")`` (or the aider name capture) from the name, which
gets no tag when stripped to nothing (``^`` and ``$`` match at each line, ``.``
does not cross lines; a regex that does not compile raises ``Error`` from
``TagsConfiguration.new``).

As in ``tree-sitter tags``, a name gets one tag, from the first pattern that
tags it, and a match that captures ``@ignore`` but no tagged node claims its
``@name`` (else the ``@ignore`` node) for no tag. With locals, references to
names defined in an enclosing ``@local.scope`` are not tagged.

Language configuration
----------------------

``LanguageConfiguration.load("path/to/tree-sitter.json")`` reads the
``grammars`` of a grammar repository: ``name``, ``scope``, ``directory``,
``file_types``, the absolute paths of its ``highlights``, ``injections``,
``locals`` and ``tags`` queries (from the file, else ``queries/<kind>.scm``
when present), and ``injection_regex``, ``first_line_regex``,
``content_regex``. ``parse(json, root)`` reads text instead; invalid input
raises ``Error``. ``config.query("highlights")`` reads the files of a kind
(``"highlights"``, ``"injections"``, ``"locals"``, ``"tags"``) and joins them,
or returns ``nil``; an unreadable file raises ``Error``.

.. code-block:: crystal

   configs = TreeSitter::LanguageConfiguration.load("tree-sitter-ruby/tree-sitter.json")
   config  = TreeSitter::LanguageConfiguration.detect(configs, "bin/tool", File.read("bin/tool"))
   config.try &.load_language

``detect(configs, path, content = nil)`` matches the file name or extension
against ``file_types``, prefers a match whose ``content_regex`` matches
*content*, and otherwise tries ``first_line_regex`` on the first line (a
shebang). ``for_injection(configs, name)`` finds the configuration for an
injected language name by ``injection_regex``, then by name.
