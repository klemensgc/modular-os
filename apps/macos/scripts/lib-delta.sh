# Używa funkcji release-appcast.sh. Tylko jawne --delta-from w potoku GitHub.
# Weryfikacja starej aplikacji zwraca CFBundleVersion i rozmiar pliku wykonywalnego Sparkle
# do wstępnej kontroli przed pobraniem (https://sparkle-project.org/documentation/delta-updates/).
tozsamosc_delty() {  # <stara.app> <nowa.app> <CFBundleVersion nowej>
  local stara=$1 nowa=$2 cfv=$3 pl="$1/Contents/Info.plist" sp="$1/Contents/Frameworks/Sparkle.framework/Versions/B"
  local v sv sparkle pole a b team
  [ -d "$stara" ] && [ ! -L "$stara" ] && [ -f "$pl" ] || koniec "expected an older, unmodified moduleONE.app"
  v=$(plutil -extract CFBundleVersion raw -o - "$pl") || koniec "missing source version"
  sv=$(plutil -extract CFBundleShortVersionString raw -o - "$pl") || koniec "missing source short version"
  cfv_zgodny "$sv" "$v" && [ "$(porownaj_wersje "$cfv" "$v")" = 1 ] &&
    [ "$(numer_budowy_cfv "$v")" -lt "$(numer_budowy_cfv "$cfv")" ] || koniec "delta source must be an older build"
  for pole in CFBundleIdentifier SUFeedURL SUPublicEDKey; do
    a=$(plutil -extract "$pole" raw -o - "$pl") || koniec "delta source lacks $pole"
    b=$(plutil -extract "$pole" raw -o - "$nowa/Contents/Info.plist") || koniec "missing $pole"
    [ -n "$a" ] && [ "$a" = "$b" ] || koniec "delta source has different $pole"
  done
  sparkle=$(plutil -extract CFBundleShortVersionString raw -o - "$sp/Resources/Info.plist") || koniec "missing Sparkle version"
  case "$(porownaj_wersje "$sparkle" 2.7)" in 0|1) ;; *) koniec "delta v4 requires Sparkle 2.7 or later" ;; esac
  [ -f "$sp/Sparkle" ] && [ "$(stat -f %Lp "$sp/Sparkle")" = 755 ] || koniec "invalid source Sparkle executable"
  for a in "$stara" "$nowa"; do
    codesign --verify --deep --strict "$a" || koniec "invalid app signature for delta"
  done
  team=$(codesign -dv "$nowa" 2>&1 | sed -n 's/^TeamIdentifier=//p')
  [[ $team =~ ^[A-Z0-9]{10}$ ]] && [ "$team" = "$(codesign -dv "$stara" 2>&1 | sed -n 's/^TeamIdentifier=//p')" ] ||
    koniec "delta apps must have the same signing team"
  printf '%s %s\n' "$v" "$(stat -f %z "$sp/Sparkle")"
}

# diff -r na macOS rozwija dowiązania Sparkle i pomija całe katalogi jako cykle.
# Porównaj ścieżki, tryby, cele dowiązań i treść. Właściciel i data mogą zmienić się po skopiowaniu z DMG.
ten_sam_bundle() {
  python3 -I - "$1" "$2" <<'PY'
import hashlib, os, stat, sys

def tree(folder):
    entries = {}
    with os.scandir(folder) as files:
        for item in files:
            mode = item.stat(follow_symlinks=False).st_mode
            if stat.S_ISLNK(mode):
                value = os.readlink(item.path)
            elif stat.S_ISDIR(mode):
                value = tree(item.path)
            elif stat.S_ISREG(mode):
                h = hashlib.sha256()
                with open(item.path, "rb") as f:
                    for block in iter(lambda: f.read(1024 * 1024), b""):
                        h.update(block)
                value = h.digest()
            else:
                sys.exit("Unexpected file type in app")
            entries[item.name] = (mode, value)
    return entries

sys.exit(tree(sys.argv[1]) != tree(sys.argv[2]))
PY
}

# Cel pochodzi wprost z obrazu o sprawdzonej sumie. Montowanie tylko do odczytu, bez okna Findera.
zbuduj_delte() (  # <stara.app> <nowa.app> <obraz.dmg> <wynik.delta> <katalog roboczy>
  local bin mnt cel odtworzona="$5/moduleONE.app"
  bin="$(katalog_sparkle)/bin/BinaryDelta"
  [ -x "$bin" ] || koniec "no BinaryDelta. Run apps/macos/scripts/fetch-vendor.sh"
  mnt=$(mktemp -d "$5/mnt.XXXXXX")
  hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$mnt" "$3" || koniec "cannot mount the image read-only"
  trap 'hdiutil detach -quiet "$mnt" || blad "cannot unmount $mnt"' EXIT
  cel="$mnt/moduleONE.app"
  codesign --verify --deep --strict "$cel" && ten_sam_bundle "$2" "$cel" ||
    koniec "the signed app in the image does not match the release folder"
  z_limitem 600 "delta creation timed out" "$bin" create --version 4 --compression lzma "$1" "$cel" "$4" ||
    koniec "could not create delta"
  z_limitem 180 "delta verification timed out" "$bin" apply "$1" "$odtworzona" "$4" ||
    koniec "could not apply delta"
  codesign --verify --deep --strict "$odtworzona" && ten_sam_bundle "$cel" "$odtworzona" ||
    koniec "patched app differs from the signed app in the image"
  hdiutil detach -quiet "$mnt" || koniec "cannot unmount $mnt"
  trap - EXIT
)
