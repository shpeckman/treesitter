/**
 * @file gitignore grammar: the pattern format of .gitignore, .git/info/exclude,
 * core.excludesFile and sparse-checkout files.
 *
 * Follows git's reading of the format (https://git-scm.com/docs/gitignore and
 * wildmatch.c): lines without blank lines between them form a section; a
 * pattern is split into path segments; `**` is a globstar only as a whole
 * segment; unescaped trailing spaces are dropped. Written after the node
 * layout of shunsambongi/tree-sitter-gitignore (MIT).
 */

/// <reference types="tree-sitter-cli/dsl" />
// @ts-check

// The characters a pattern escapes meaningfully; any other escape is redundant.
const ESCAPED = '\\\\*?\\[\\] !#';

// Characters of a literal run: everything but separators, wildcards, brackets,
// escapes and line ends.
const LITERAL_CHAR = '[^ \\\\/*?\\[\\r\\n]';

const CHARACTER_CLASSES = [
  'alnum', 'alpha', 'blank', 'cntrl', 'digit', 'graph',
  'lower', 'print', 'punct', 'space', 'upper', 'xdigit',
];

module.exports = grammar({
  name: 'gitignore',

  extras: _ => [],

  // Line ends and trailing spaces need lookahead past the spaces.
  externals: $ => [$._newline, $._blank, $.trailing_space],

  conflicts: $ => [[$._bracket_item, $.range]],

  rules: {
    document: $ => seq(
      optional($._blank),
      optional(seq($.section, repeat(seq($._blank, $.section)), optional($._blank))),
    ),

    // Lines up to a blank line.
    section: $ => seq($._line, repeat(seq($._newline, $._line))),

    _line: $ => seq(choice($.comment, $.pattern), optional($.trailing_space)),

    // A `#` that starts a line; elsewhere `#` is a literal.
    comment: _ => token(prec(1, /#[^\r\n]*/)),

    pattern: $ => seq(
      optional(field('negation', alias(token(prec(1, '!')), $.negation))),
      optional(field('anchor', alias('/', $.anchor))),
      $.segment,
      repeat(seq(alias('/', $.separator), $.segment)),
      optional(field('directory', alias('/', $.directory_marker))),
    ),

    segment: $ => choice(
      prec(1, alias($._stars, $.globstar)),
      repeat1(choice(
        $.literal,
        $.escape,
        $.redundant_escape,
        $.wildcard,
        $.any_char,
        $.bracket,
        alias($._stars, $.invalid_globstar),
      )),
    ),

    // Spaces inside a run are literal; trailing ones are `trailing_space`.
    literal: _ => new RegExp(`( *${LITERAL_CHAR})+| +`),

    escape: _ => token(seq('\\', new RegExp(`[${ESCAPED}]`))),

    redundant_escape: _ => token(seq('\\', new RegExp(`[^${ESCAPED}\\r\\n]`))),

    wildcard: _ => '*',

    any_char: _ => '?',

    _stars: _ => token(prec(1, /\*\*+/)),

    bracket: $ => seq(
      '[',
      optional(field('negation', alias(choice('!', '^'), $.negation))),
      // A `]` right after the opening (and negation) is a character.
      choice(
        seq(alias(']', $.bracket_char), repeat($._bracket_item)),
        repeat1($._bracket_item),
      ),
      ']',
    ),

    // A `-` that starts no range is a character: `[-a]`, `[a-]`.
    _bracket_item: $ => choice(
      $.range,
      $.character_class,
      $._range_end,
      alias('-', $.bracket_char),
    ),

    range: $ => seq(
      field('start', $._range_end),
      '-',
      field('end', $._range_end),
    ),

    _range_end: $ => choice($.bracket_char, $.escape, $.redundant_escape),

    bracket_char: _ => /[^\\\]\/\r\n-]/,

    character_class: _ => token(seq('[:', choice(...CHARACTER_CLASSES), ':]')),
  },
});
