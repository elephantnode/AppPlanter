#!/bin/zsh
# plant — 現在のディレクトリを AppPlanter に登録する薄いラッパー。
#
# appplanter:// を組み立てて `open` に渡すだけで、登録そのものはアプリ側が行う。
# アプリは受け取った内容を確認シートに出すので、ここから直接データが書かれることはない。

set -e -u

readonly SCHEME="appplanter"

usage() {
	cat <<'EOF'
Usage: plant add [options]

Options:
  --name NAME    App name (default: the directory name)
  --dir PATH     Working directory (default: the current directory)
  --cmd CMD      Shell command to run (default: detected by AppPlanter)
  --url URL      Local URL (http:// or https:// only)
  --group NAME   Group to put the app in (must already exist)
  --no-menu      Do not show the app in the menu bar
  -h, --help     Show this help

Example:
  cd ~/projects/my-site && plant add --cmd "npm run dev"
EOF
}

# パーセントエンコード。
#
# LC_ALL=C を効かせてバイト単位で回すのが肝。文字単位で回すと日本語など
# マルチバイトのディレクトリ名が壊れる。
urlencode() {
	local input=$1
	local out="" i c
	local LC_ALL=C
	for (( i = 1; i <= ${#input}; i++ )); do
		c=${input[i]}
		case $c in
			([a-zA-Z0-9._~-]) out+=$c ;;
			(*) out+=$(printf '%%%02X' "'$c") ;;
		esac
	done
	print -r -- "$out"
}

# 値が空でないときだけ &key=value を足す
append_param() {
	local key=$1 value=$2
	[[ -z $value ]] && return 0
	query+="&${key}=$(urlencode "$value")"
}

cmd_add() {
	local name="" dir="" command="" local_url="" group="" show_in_menu=1

	while (( $# > 0 )); do
		case $1 in
			(--name) name=${2-}; shift 2 ;;
			(--dir) dir=${2-}; shift 2 ;;
			(--cmd) command=${2-}; shift 2 ;;
			(--url) local_url=${2-}; shift 2 ;;
			(--group) group=${2-}; shift 2 ;;
			(--no-menu) show_in_menu=0; shift ;;
			(-h|--help) usage; return 0 ;;
			(*) print -ru2 -- "plant: unknown option: $1"; usage >&2; return 2 ;;
		esac
	done

	[[ -z $dir ]] && dir=$PWD
	# 相対パスで渡された場合もここで絶対パスにしておく（アプリ側は絶対パスしか受けない）。
	if [[ -d $dir ]]; then
		dir=${dir:A}
	fi

	local query="dir=$(urlencode "$dir")"
	append_param "name" "$name"
	append_param "cmd" "$command"
	append_param "url" "$local_url"
	append_param "group" "$group"
	(( show_in_menu == 0 )) && query+="&menu=0"

	open "${SCHEME}://add?${query}"
}

main() {
	if (( $# == 0 )); then
		usage >&2
		return 2
	fi

	local subcommand=$1
	shift

	case $subcommand in
		(add) cmd_add "$@" ;;
		(-h|--help|help) usage ;;
		(*) print -ru2 -- "plant: unknown command: $subcommand"; usage >&2; return 2 ;;
	esac
}

main "$@"
