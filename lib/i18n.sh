# Part of OmaControl. Sourced by bin/omacontrol; not run on its own.
#
# The words lib/ puts on screen, in the language the window is in. Most of the
# window's words live in QML and are looked up there, through ui/Strings.qml;
# this is for the sentences only a reader of the system can finish — "/boot is
# 91 % full" — and for the search index, which is made of QML's words without
# QML being there to look them up.

I18N_DIR="${OMACONTROL_I18N_DIR:-$OMACONTROL_LIB/../i18n}"

declare -gA I18N=()
I18N_JSON=''

# The shell's own test for a language code, and its own answer to a missing or
# mangled one: English.
i18n_language() {
  local file=${OMARCHY_LANGUAGE_FILE:-${XDG_CONFIG_HOME:-$HOME_DIR/.config}/omarchy/language} code=''
  [[ -r $file ]] && code=$(<"$file")
  code=${code//[[:space:]]/}
  [[ $code =~ ^[a-z]{2,3}(-[A-Za-z]{2})?$ ]] && printf '%s' "$code" || printf 'en'
}

i18n_file() {
  [[ -r $I18N_DIR/$1.json ]] && printf '%s' "$I18N_DIR/$1.json" || printf '/dev/null'
}

# English under the base language under the reader's own (es under es-MX), the
# layering Commons.Translations does. It has to be the same one: an index in a
# different language from the rows counts eleven matches and shows none.
#
# Once per run of the script. A reader that forks calls this in the parent, or
# every `$(t …)` below it loads the catalogs again for itself.
i18n_load() {
  [[ -n $I18N_JSON ]] && return
  local code out
  code=$(i18n_language)
  # A catalog that does not parse is skipped rather than taking English down
  # with it, which is also what the shell does with one.
  out=$(jq -rn --rawfile en "$(i18n_file en)" --rawfile base "$(i18n_file "${code%%-*}")" \
    --rawfile own "$(i18n_file "$code")" '
      [ $en, $base, $own | (try fromjson catch {}) | objects ] | add
      | map_values(if type == "object" then .other else . end | strings)
      | "I18N_JSON=\(tojson | @sh)",
        "I18N=(\([to_entries[] | "[\(.key | @sh)]=\(.value | @sh)"] | join(" ")))"')
  # Every key and value is quoted by jq's @sh, so nothing in a translation is
  # read as code. Handed over whole because bash is slow at this size: taking
  # it apart with `read` or `${out%%…}` costs more than the rest of a search.
  eval "$out"
  [[ -n $I18N_JSON ]] || I18N_JSON='{}'
}

# The string for a key, its %1, %2… filled from the arguments. Filled from the
# right in one pass, so a value that itself holds a "%2" or an "&" comes out
# as it went in.
t() {
  i18n_load
  local text=${I18N[$1]:-$1} tail='' n
  shift
  while [[ $text =~ ^(.*)%([1-9])(.*)$ ]]; do
    n=${BASH_REMATCH[2]}
    tail="${!n-%$n}${BASH_REMATCH[3]}$tail"
    text=${BASH_REMATCH[1]}
  done
  printf '%s' "$text$tail"
}
