const API_REFERENCE = /`(?:#[A-Za-z_][A-Za-z0-9_]*[?!]?(?:\([^()\r\n]*\))?|\.[A-Za-z_][A-Za-z0-9_]*[?!]?(?:\([^()\r\n]*\))?|(?:[A-Z][A-Za-z0-9_]*|self)(?:::[A-Z][A-Za-z0-9_]*)*(?:[#.][A-Za-z_][A-Za-z0-9_]*[?!]?)?(?:\([^()\r\n]*\))?)`/;

module.exports = grammar({
  name: 'crystal_doc',

  extras: $ => [],

  conflicts: $ => [
    [$.paragraph],
  ],

  rules: {
    document: $ => repeat(choice(
      $.blank_line,
      $.fenced_code_block,
      seq(choice(
        $.directive,
        $.admonition,
        $.atx_heading,
        $.thematic_break,
        $.list_item,
        $.block_quote,
        $.link_reference_definition,
      ), optional($._newline)),
      $.paragraph,
    )),

    blank_line: $ => token(/[ \t]*(?:\r\n|\n)/),

    directive: $ => prec.right(seq(
      field('name', $.directive_name),
      optional(/[ \t]+/),
    )),

    directive_name: $ => token(prec(10, /[ \t]{0,3}:(?:ditto|nodoc|showdoc|inherit):/)),

    admonition: $ => choice(
      prec.right(seq(
        field('keyword', $.admonition_keyword),
        optional($._inline),
      )),
      field('keyword', alias($.bare_admonition_keyword, $.admonition_keyword)),
    ),

    bare_admonition_keyword: $ => token(prec(1, /[ \t]{0,3}(?:BUG|DEPRECATED|EXPERIMENTAL|FIXME|NOTE|OPTIMIZE|TODO|WARNING)/)),

    admonition_keyword: $ => token(prec(10, choice(
      /[ \t]{0,3}(?:BUG|DEPRECATED|EXPERIMENTAL|FIXME|NOTE|OPTIMIZE|TODO|WARNING)(?::|[ \t]+)/,
      /[ \t]{0,3}(?:BUG|DEPRECATED|EXPERIMENTAL|FIXME|NOTE|OPTIMIZE|TODO|WARNING)(?:\r\n|\n)/,
    ))),

    atx_heading: $ => prec.right(seq(
      $.heading_marker,
      optional($._inline),
      optional($.closing_sequence),
    )),

    heading_marker: $ => token(prec(8, /[ \t]{0,3}#{1,6}[ \t]+/)),
    closing_sequence: $ => token(prec(7, /[ \t]+#+[ \t]*/)),

    thematic_break: $ => token(prec(8, choice(
      /[ \t]{0,3}(?:\*[ \t]*){3,}/,
      /[ \t]{0,3}(?:-[ \t]*){3,}/,
      /[ \t]{0,3}(?:_[ \t]*){3,}/,
    ))),

    list_item: $ => prec.right(seq(
      field('marker', $.list_marker),
      optional($._inline),
    )),

    list_marker: $ => token(prec(7, /[ \t]{0,6}(?:[-+*]|[0-9]{1,9}[.)])[ \t]+/)),

    block_quote: $ => prec.right(seq(
      $.quote_marker,
      optional($._inline),
    )),

    quote_marker: $ => token(prec(7, /[ \t]{0,3}>[ \t]?/)),

    link_reference_definition: $ => seq(
      $._link_open,
      field('label', alias($.link_text, $.link_label)),
      ']:',
      optional(token(prec(2, /[ \t]+/))),
      field('destination', $.link_destination),
      optional(seq(token(prec(2, /[ \t]+/)), field('title', $.link_title))),
    ),

    link_destination: $ => token(/[^ \t)\r\n]+/),
    link_title: $ => token(prec(2, choice(/"[^"\r\n]*"/, /'[^'\r\n]*'/, /\([^()\r\n]*\)/))),

    fenced_code_block: $ => choice(
      seq(
        field('fence', $.fence_open),
        optional(seq(optional(token(prec(2, /[ \t]+/))), field('info', $.info_string))),
      ),
      prec.right(seq(
        field('fence', $.fence_open),
        optional(seq(optional(token(prec(2, /[ \t]+/))), field('info', $.info_string))),
        $._newline,
        choice(
          seq(field('close', $.fence_close), optional($._newline)),
          seq(
            repeat1($.code_line),
            optional(seq(field('close', $.fence_close), optional($._newline))),
          ),
        ),
      )),
    ),

    fence_open: $ => token(prec(9, /[ \t]{0,3}(?:`{3,}|~{3,})/)),
    info_string: $ => token(prec(2, /[A-Za-z0-9_+-]+/)),
    code_line: $ => seq(optional($.code_text), $._newline),
    code_text: $ => token(prec(2, /[^\r\n]+/)),
    fence_close: $ => token(prec(10, /[ \t]{0,3}(?:`{3,}|~{3,})[ \t]*/)),

    paragraph: $ => seq(
      $._inline,
      repeat(seq($._newline, $._inline)),
      optional($._newline),
    ),

    _inline: $ => prec.dynamic(1, prec.right(repeat1(choice(
      $.api_reference,
      $.strong_emphasis,
      $.emphasis,
      $.strikethrough,
      $.code_span,
      $.image,
      $.link,
      $.autolink,
      $.html_tag,
      $.entity,
      $.text,
    )))),

    api_reference: $ => token(prec(6, API_REFERENCE)),
    strong_emphasis: $ => token(prec(4, choice(
      /\*\*[^*\r\n]+\*\*/,
      /__[^_\r\n]+__/,
    ))),
    emphasis: $ => token(prec(3, choice(
      /\*[^*\r\n]+\*/,
      /_[^_\r\n]+_/,
    ))),
    strikethrough: $ => token(prec(3, /~~[^~\r\n]+~~/)),
    code_span: $ => token(prec(2, /`[^`\r\n]+`/)),

    image: $ => seq(
      token(prec(4, '![')),
      field('text', $.link_text),
      '](',
      field('destination', $.link_destination),
      ')',
    ),

    link: $ => seq(
      $._link_open,
      field('text', $.link_text),
      '](',
      field('destination', $.link_destination),
      ')',
    ),

    _link_open: $ => token(prec(4, '[')),
    link_text: $ => token(/[^]\r\n]+/),
    autolink: $ => token(prec(2, /<[A-Za-z][A-Za-z0-9+.-]*:[^>\r\n]+>/)),
    html_tag: $ => token(prec(1, /<\/?[A-Za-z][^>\r\n]*>/)),
    entity: $ => token(prec(2, /&(?:[A-Za-z][A-Za-z0-9]+|#[0-9]+|#x[0-9A-Fa-f]+);/)),
    text: $ => token(prec(1, /[^`\[\]!<>*_~&\r\n]+|[^\r\n]/)),

    _newline: $ => token(prec(1, /\r\n|\n/)),
  },
});
