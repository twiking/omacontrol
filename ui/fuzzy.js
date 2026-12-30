.pragma library

// A filter that forgives a slip of the fingers. Every word the reader typed
// has to be in at least one of the fields, as it stands or, when nothing in
// the list has it as it stands, a typo away.
//
// How many typos a word is allowed grows with its length: "vlc" is too short
// to tell from "vim" and "var" by edit distance alone, "firefx" is not. A
// transposition counts as one slip, since "ifrefox" is the commonest one.

function tolerance(length) {
  if (length <= 3) return 0
  if (length <= 7) return 1
  return 2
}

// Slips between a typed word and the start of a real one, however much of it
// has been typed: "chrmi" is on its way to Chromium, not a mistake for a word
// of five letters. Optimal string alignment, giving up once past `limit`.
function slips(token, word, limit) {
  var n = token.length, m = Math.min(word.length, n + limit)
  if (n - m > limit) return limit + 1
  var before = null
  var prev = []
  for (let j = 0; j <= m; j++) prev.push(j)
  for (let i = 1; i <= n; i++) {
    let row = [i]
    for (let j = 1; j <= m; j++) {
      let cost = token[i - 1] === word[j - 1] ? 0 : 1
      let d = Math.min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + cost)
      if (before !== null && j > 1 && token[i - 1] === word[j - 2] && token[i - 2] === word[j - 1])
        d = Math.min(d, before[j - 2] + 1)
      row.push(d)
    }
    if (Math.min.apply(null, row) > limit) return limit + 1
    before = prev
    prev = row
  }
  return Math.min.apply(null, prev)
}

function has(token, fields) {
  for (let i = 0; i < fields.length; i++)
    if (fields[i].indexOf(token) !== -1) return true
  return false
}

function nearly(token, fields) {
  if (has(token, fields)) return true
  var limit = tolerance(token.length)
  if (limit === 0) return false
  for (let i = 0; i < fields.length; i++) {
    let words = fields[i].split(/[\s\-_.,:;\/()+@]+/)
    for (let w = 0; w < words.length; w++)
      if (words[w] !== "" && slips(token, words[w], limit) <= limit) return true
  }
  return false
}

// The items the reader's words leave, in the order they came. `fieldsOf` says
// what an item can be found by; a field it has no value for is passed over
// rather than read as the word "undefined".
//
// Near misses only when there is no hit: among thirteen hundred packages
// "code" is a letter from "core", "node" and "mode", and the reader who
// spelled it right did not ask for those.
function filter(query, items, fieldsOf) {
  var tokens = String(query).toLowerCase().split(/\s+/).filter(function(t) { return t !== "" })
  if (tokens.length === 0) return items

  var fields = items.map(function(item) {
    return fieldsOf(item)
      .filter(function(v) { return v !== undefined && v !== null })
      .map(function(v) { return String(v).toLowerCase() })
  })
  function found(test) {
    return items.filter(function(item, i) {
      return tokens.every(function(token) { return test(token, fields[i]) })
    })
  }
  var exact = found(has)
  return exact.length > 0 ? exact : found(nearly)
}
