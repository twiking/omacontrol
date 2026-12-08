.pragma library

// A filter that forgives a slip of the fingers. Every word the reader typed
// has to be found in at least one of the fields, and "found" means a plain
// substring first and, failing that, a word that is a typo away from it.
//
// How many typos a word is allowed grows with its length: "vlc" is too short
// to tell from "vim" and "var" by edit distance alone, "firefx" is not. A
// transposition counts as one slip, since "ifrefox" is the commonest one.

function tolerance(length) {
  if (length <= 3) return 0
  if (length <= 7) return 1
  return 2
}

// Optimal string alignment distance, bailing out once it passes `limit`.
function distance(a, b, limit) {
  var n = a.length, m = b.length
  if (Math.abs(n - m) > limit) return limit + 1
  var prev2 = null
  var prev = []
  for (var j = 0; j <= m; j++) prev.push(j)
  for (var i = 1; i <= n; i++) {
    var row = [i]
    var best = i
    for (j = 1; j <= m; j++) {
      var cost = a.charCodeAt(i - 1) === b.charCodeAt(j - 1) ? 0 : 1
      var d = Math.min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + cost)
      if (prev2 !== null && i > 1 && j > 1
          && a.charCodeAt(i - 1) === b.charCodeAt(j - 2)
          && a.charCodeAt(i - 2) === b.charCodeAt(j - 1))
        d = Math.min(d, prev2[j - 2] + 1)
      row.push(d)
      if (d < best) best = d
    }
    if (best > limit) return limit + 1
    prev2 = prev
    prev = row
  }
  return prev[m]
}

// A word is near enough when it is a typo away from the typed one, or from
// the start of it: typing "chromi" is not a mistake, it is not finished.
function near(token, word, limit) {
  if (distance(token, word, limit) <= limit) return true
  return word.length > token.length
    && distance(token, word.slice(0, token.length), limit) <= limit
}

function matchesToken(token, fields) {
  var limit = tolerance(token.length)
  for (var i = 0; i < fields.length; i++)
    if (fields[i].indexOf(token) >= 0) return true
  if (limit === 0) return false
  for (i = 0; i < fields.length; i++) {
    var words = fields[i].split(/[^a-z0-9]+/)
    for (var w = 0; w < words.length; w++)
      if (words[w] !== "" && near(token, words[w], limit)) return true
  }
  return false
}

// `values` is whatever the row can be found by — name, id, version. Anything
// that is not text is skipped rather than read as the word "undefined".
function matches(query, values) {
  var tokens = String(query).toLowerCase().split(/\s+/)
  var fields = []
  for (var i = 0; i < values.length; i++)
    if (values[i] !== undefined && values[i] !== null && String(values[i]) !== "")
      fields.push(String(values[i]).toLowerCase())
  for (i = 0; i < tokens.length; i++)
    if (tokens[i] !== "" && !matchesToken(tokens[i], fields)) return false
  return true
}
