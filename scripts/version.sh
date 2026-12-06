#!/bin/zsh
set -euo pipefail

version_file="${0:A:h:h}/Support/Version.xcconfig"

usage() {
  print -u2 "Usage: $0 show"
  print -u2 "       $0 set|check VERSION"
  print -u2 "       $0 check-app APP_PATH [VERSION]"
  print -u2 "       $0 check-feed APPCAST_PATH VERSION DOWNLOAD_URL"
  exit 2
}

validate_version() {
  if [[ ! "$1" =~ '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' ]]; then
    print -u2 "Expected a stable release version such as 1.2.0, got '$1'."
    exit 2
  fi
}

assert_matches() {
  if [[ "$2" != "$3" ]]; then
    print -u2 "$1: expected '$3', got '$2'."
    exit 1
  fi
}

case "${1:-}" in
  show) (( $# == 1 )) || usage ;;
  set|check) (( $# == 2 )) || usage ;;
  check-app) (( $# == 2 || $# == 3 )) || usage ;;
  check-feed) (( $# == 4 )) || usage ;;
  *) usage ;;
esac

if [[ "$1" == set ]]; then
  version="${2#v}"
  validate_version "$version"
  temp_file="$(mktemp "$version_file.XXXXXX")"
  trap 'rm -f "$temp_file"' EXIT
  printf 'MARKETING_VERSION = %s\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n' "$version" > "$temp_file"
  chmod 644 "$temp_file"
  mv "$temp_file" "$version_file"
  print "Paopei version set to $version."
  exit 0
fi

if (( $# >= 3 )); then
  version="${3#v}"
else
  version="$(sed -n 's/^MARKETING_VERSION = //p' "$version_file")"
fi
validate_version "$version"

case "$1" in
  show)
    print "$version"
    ;;
  check)
    assert_matches "$version_file" "$version" "${2#v}"
    ;;
  check-app)
    plist="$2/Contents/Info.plist"
    for key in CFBundleShortVersionString CFBundleVersion; do
      actual="$(/usr/bin/plutil -extract "$key" raw -expect string "$plist")"
      assert_matches "$plist ($key)" "$actual" "$version"
    done
    ;;
  check-feed)
    item='/rss/channel/item'
    assert_matches "$2 (item count)" "$(/usr/bin/xmllint --nonet --xpath "count($item)" "$2")" 1
    for key in version shortVersionString; do
      field="$item/*[local-name()='$key' and namespace-uri()='http://www.andymatuschak.org/xml-namespaces/sparkle']"
      actual="$(/usr/bin/xmllint --nonet --xpath "string($field)" "$2")"
      assert_matches "$2 (sparkle:$key)" "$actual" "$version"
    done
    actual="$(/usr/bin/xmllint --nonet --xpath "string($item/enclosure/@url)" "$2")"
    assert_matches "$2 (download URL)" "$actual" "$4"
    ;;
esac
