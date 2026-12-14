(subject) @markup.heading @spell

(message) @spell

(comment) @comment

(scissors) @comment

(summary
  (header) @markup.heading)

(branch) @string.special

(commit) @constant

(item) @constant

(user) @label

(path) @string.special.path

(change
  kind: _ @keyword)

(trailer
  key: (trailer_key) @label)

(rebase_command) @keyword

[
  ":"
  "="
  "->"
] @punctuation.delimiter
