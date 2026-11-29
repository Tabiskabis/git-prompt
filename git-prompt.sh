# __naive_git_ps1: a fast __git_ps1 replacement that never forks
#
# mind that any $() or `` in PS1 forks a subshell, slowing the prompt.
# Using PROMPT_COMMAND="__naive_git_ps1" is faster but requires customizing
# if you use other command substitutions in your PS1. Alternatively,
# PS1 can use the nofork command substitution ${ cmd; } since bash 5.3.
#
# it shows:
#   branch, (shortsha...) when detached, BARE:, GIT_DIR!, |SPARSE or ?,
#   |REBASE n/m, |AM, |AM/REBASE, |MERGING, |CHERRY-PICKING, |REVERTING,
#   |BISECTING, colors with GIT_PS1_SHOWCOLORHINTS
#   GIT_PS1_SHOWSTASHSTATE   $   something is stashed
#   GIT_PS1_SHOWDIRTYSTATE   #   unborn branch (no commit yet). that's all:
#                                * and + need git.
#   GIT_PS1_SHOWUPSTREAM     =   branch and upstream are the same commit
#                            <>  they differ. which way (ahead, behind,
#                                diverged) needs a commit walk, i.e. git.
#                                "verbose" gives |u= and |u<> instead,
#                                "verbose name" appends e.g. origin/main.
#   also honored: GIT_PS1_STATESEPARATOR, GIT_PS1_COMPRESSSPARSESTATE,
#   GIT_PS1_OMITSPARSESTATE, GIT_PS1_COLOR_PRE / GIT_PS1_COLOR_POST.
#
# config: reads only the repo's own config ($GIT_COMMON_DIR/config) and, in
# repos with extensions.worktreeConfig, the worktree's config.worktree.
# keys used: core.bare, core.sparseCheckout, and with GIT_PS1_SHOWUPSTREAM
# branch.<name>.remote, branch.<name>.merge and remote.<name>.fetch.
# system and global (user) config is ignored for complexity reasons.
#
# features gone (compared to __git_ps1), because each needs to run git:
#   * and + (dirty, staged), % (untracked), |CONFLICT, ahead/behind counts,
#   GIT_PS1_DESCRIBE_STYLE (detached always shows the short sha).
#
# unsupported: reftable repos (shows "(reftable)"), GIT_DIR / GIT_WORK_TREE /
#   GIT_CEILING_DIRECTORIES, core.preferSymlinkRefs, svn upstreams,
#   bash.* config overrides. All are too complex to find without using git.

__naive_git_ps1 ()
{
	#set -x
	# preserve exit status
	local exit="$?"
	local pcmode=no
	local detached=no
	local ps1pc_start='\u@\h:\w '
	local ps1pc_end='\$ '
	if [ -n "${ZSH_VERSION-}" ]; then
		ps1pc_start='%n@%m:%~ '
		ps1pc_end='%# '
	fi
	local printf_format=' (%s)'
	local dir="$PWD"
	local LF=$'\n'
	local TAB=$'\t'
 
	case "$#" in
		2|3) pcmode=yes
		     ps1pc_start="$1"
		     ps1pc_end="$2"
		     printf_format="${3:-$printf_format}"
		     # set PS1 to a plain prompt so that we can
		     # simply return early if the prompt should not
		     # be decorated
		     PS1="$ps1pc_start$ps1pc_end"
		;;
		0|1) printf_format="${1:-$printf_format}"
		;;
		*)   return "$exit"
		;;
	esac
 
	# ps1_expanded:  This variable is set to 'yes' if the shell
	# subjects the value of PS1 to parameter expansion:
	#
	#   * bash does unless the promptvars option is disabled
	#   * zsh does not unless the PROMPT_SUBST option is set
	#   * POSIX shells always do
	#
	# If the shell would expand the contents of PS1 when drawing
	# the prompt, a raw ref name must not be included in PS1.
	# This protects the user from arbitrary code execution via
	# specially crafted ref names.  For example, a ref named
	# 'refs/heads/$(IFS=_;cmd=sudo_rm_-rf_/;$cmd)' might cause the
	# shell to execute 'sudo rm -rf /' when the prompt is drawn.
	#
	# Instead, the ref name should be placed in a separate global
	# variable (in the __git_ps1_* namespace to avoid colliding
	# with the user's environment) and that variable should be
	# referenced from PS1.  For example:
	#
	#     __git_ps1_foo=$(do_something_to_get_ref_name)
	#     PS1="...stuff...\${__git_ps1_foo}...stuff..."
	#
	# If the shell does not expand the contents of PS1, the raw
	# ref name must be included in PS1.
	#
	# The value of this variable is only relevant when in pcmode.
	#
	local ps1_expanded=yes
	local prompt_bang=no
	if [ -n "${ZSH_VERSION-}" ]; then
		[[ -o PROMPT_SUBST ]] || ps1_expanded=no
		[[ -o PROMPT_BANG ]] && prompt_bang=yes
		# from here on zsh's own defaults apply (no splitting of unquoted
		# variables, no KSH_ARRAYS, no EXTENDED_GLOB, ...), whatever the
		# user has set, here and in the helpers called from here. -L puts
		# the user's options back on return.
		emulate -LR zsh
	else
		shopt -q promptvars || ps1_expanded=no
	fi
 
	local inside_gitdir=false
	local head_file=""
	# search for HEAD file
	while [[ -n "$dir" ]]; do
		head_file=""
		# is .git a file pointing to the gitdir? then this is a linked worktree or a submodule
		if [ -f "$dir/.git" ] && { __naive_git_eread "$dir/.git" head_file || [ -n "$head_file" ]; }; then
			head_file="${head_file#gitdir: }/HEAD"
			# is the path relative?
			if [[ "${head_file:0:1}" != "/" ]] && [[ "${head_file:1:2}" != ":/" ]]; then
				head_file="$dir/$head_file"
			fi
			# break loop if referenced file exists
			[[ -f "$head_file" ]] && break
		fi
 
		# is this the top-level?
		head_file="$dir/.git/HEAD"
		[[ -f "$head_file" ]] && break
 
		# is this the git-dir? (a HEAD file alone is not enough, e.g. .git/logs/HEAD)
		head_file="$dir/HEAD"
		if [[ -f "$head_file" ]] && [[ -d "$dir/objects" || -f "$dir/commondir" ]]; then
			inside_gitdir=true
			break
		fi
 
		# go up to the parent directory
		dir="${dir%/*}"
	done
 
	# the loop only runs out (instead of breaking) when no repo was found
	if [[ -z "$dir" ]]; then
		return "$exit"
	fi
 
	local g="${head_file%/HEAD}"
 
	# the common dir holds config, refs and packed-refs. it differs from $g only
	# in linked worktrees, where $g/commondir points to it. submodules have their
	# own complete gitdir in .git/modules/<name> and no commondir file.
	local common=""
	__naive_git_eread "$g/commondir" common
	case "$common" in
	"")	common="$g" ;;
	/*|?:/*) ;;
	*)	common="$g/$common" ;;
	esac
 
	# reftable repos keep a dummy HEAD ("ref: refs/heads/.invalid") and refs in
	# binary tables under $common/reftable, which builtins can't read
	local ref_format=files
	[ -d "$common/reftable" ] && ref_format=reftable
 
	local r=""
	local b=""
	local step=""
	local total=""
	local head=""
	local todo=""
	if [ -d "$g/rebase-merge" ]; then
		__naive_git_eread "$g/rebase-merge/head-name" b
		__naive_git_eread "$g/rebase-merge/msgnum" step
		__naive_git_eread "$g/rebase-merge/end" total
		r="|REBASE"
	else
		if [ -d "$g/rebase-apply" ]; then
			__naive_git_eread "$g/rebase-apply/next" step
			__naive_git_eread "$g/rebase-apply/last" total
			if [ -f "$g/rebase-apply/rebasing" ]; then
				__naive_git_eread "$g/rebase-apply/head-name" b
				r="|REBASE"
			elif [ -f "$g/rebase-apply/applying" ]; then
				r="|AM"
			else
				r="|AM/REBASE"
			fi
		elif [ -f "$g/MERGE_HEAD" ]; then
			r="|MERGING"
		elif [ -f "$g/CHERRY_PICK_HEAD" ]; then
			r="|CHERRY-PICKING"
		elif [ -f "$g/REVERT_HEAD" ]; then
			r="|REVERTING"
		else
			# a multi-commit cherry-pick or revert stopped between
			# commits has no *_HEAD file, only the remaining todo list
			if __naive_git_eread "$g/sequencer/todo" todo; then
				case "$todo" in
				p[\ \	]*|pick[\ \	]*)
					r="|CHERRY-PICKING" ;;
				revert[\ \	]*)
					r="|REVERTING" ;;
				esac
			fi
			if [ -z "$r" ] && [ -f "$g/BISECT_LOG" ]; then
				r="|BISECTING"
			fi
		fi
 
		if [ -n "$b" ]; then
			:
		elif [ "$ref_format" = reftable ]; then
			b="(reftable)"
		elif ! __naive_git_eread "$g/HEAD" head; then
			return "$exit"
		else
			case "$head" in
			"ref: "*)
				head="${head#ref: }"
				b="$head"
				;;
			*)
				detached=yes
				b="(${head:0:8}...)"
				head=""
				;;
			esac
		fi
	fi
 
	if [ -n "$step" ] && [ -n "$total" ]; then
		r="$r $step/$total"
	fi
 
	# config.worktree comes second: per-worktree values win, as in git
	local bare_repo=false
	local sparseCheckout=false
	local want_up=no
	if [ -n "${GIT_PS1_SHOWUPSTREAM-}" ] && [ -n "$head" ] && [ "$inside_gitdir" = false ]; then
		want_up=yes
	fi
	local branch_name="${head#refs/heads/}"
	local up_remote="" up_merge="" fetchspecs=""
	__naive_git_config "$common/config"
	__naive_git_config "$g/config.worktree"
 
	# check-ignore takes too long to do properly
 
	local sparse=""
	if [ -z "${GIT_PS1_COMPRESSSPARSESTATE-}" ] &&
	   [ -z "${GIT_PS1_OMITSPARSESTATE-}" ] &&
	   [ "$sparseCheckout" = "true" ]; then
		sparse="|SPARSE"
	fi
 
	local i=""
	local s=""
	local h=""
	local c=""
	local p="" # short version of upstream state indicator
	local upstream="" # verbose version of upstream state indicator
 
	if [ "true" = "$inside_gitdir" ]; then
		if [ "true" = "$bare_repo" ]; then
			c="BARE:"
		else
			b="GIT_DIR!"
		fi
	else
		local head_sha=""
		if [ -n "${GIT_PS1_SHOWDIRTYSTATE-}" ] && [ -n "$head" ] &&
		   ! __naive_git_ref "$head" head_sha; then
			i="#"
		fi
 
		# stash entries live in the reflog of refs/stash, which git deletes
		# together with the ref when the last entry is dropped
		if [ -n "${GIT_PS1_SHOWSTASHSTATE-}" ] &&
		   { [ -f "$common/refs/stash" ] || [ -s "$common/logs/refs/stash" ]; }; then
			s="$"
			# zsh with PROMPT_SUBST would read "$=" (stash, then upstream
			# "=") as a parameter flag and drop both; \$ shows a plain $
			if [ -n "${ZSH_VERSION-}" ] && [ "$pcmode" = yes ] && [ "$ps1_expanded" = yes ]; then
				s='\$'
			fi
		fi
 
		if [ -n "${GIT_PS1_COMPRESSSPARSESTATE-}" ] && [ "$sparseCheckout" = "true" ]; then
			h="?"
		fi
 
		# the upstream is branch.<name>.merge mapped through the remote's
		# fetch refspecs, or the merge ref itself for remote ".".
		local up_ref=""
		if [ "$want_up" = yes ] && [ -n "$up_merge" ]; then
			if [ "$up_remote" = . ]; then
				up_ref="$up_merge"
			elif [ -n "$up_remote" ]; then
				local spec src dst pre suf
				while [ -n "$fetchspecs" ]; do
					spec="${fetchspecs%%"$LF"*}"
					fetchspecs="${fetchspecs#*"$LF"}"
					[ "${spec%%"$TAB"*}" = "$up_remote" ] || continue
					spec="${spec#*"$TAB"}"
					spec="${spec#+}"
					case "$spec" in *:*) ;; *) continue ;; esac
					src="${spec%%:*}"
					dst="${spec#*:}"
					case "$src" in
					*\**)
						pre="${src%%\**}"
						suf="${src#*\*}"
						case "$up_merge" in
						"$pre"*"$suf")
							src="${up_merge#"$pre"}"
							src="${src%"$suf"}"
							up_ref="${dst%%\**}$src${dst#*\*}"
							break
							;;
						esac
						;;
					"$up_merge")
						up_ref="$dst"
						break
						;;
					esac
				done
			fi
		fi
 
		local up_sha=""
		if [ -n "$up_ref" ] && __naive_git_ref "$up_ref" up_sha &&
		   { [ -n "$head_sha" ] || __naive_git_ref "$head" head_sha; }; then
			local same=no up_verbose="" up_name=""
			[ "$up_sha" = "$head_sha" ] && same=yes
			case " ${GIT_PS1_SHOWUPSTREAM-} " in
			*[[:space:]]verbose[[:space:]]*) up_verbose=1 ;;
			esac
			case " ${GIT_PS1_SHOWUPSTREAM-} " in
			*[[:space:]]name[[:space:]]*) up_name=1 ;;
			esac
			if [ -z "$up_verbose" ]; then
				if [ "$same" = yes ]; then p="="; else p="<>"; fi
			else
				if [ "$same" = yes ]; then upstream="|u="; else upstream="|u<>"; fi
				if [ -n "$up_name" ]; then
					up_ref="${up_ref#refs/remotes/}"
					__git_ps1_upstream_name="${up_ref#refs/heads/}"
					if [ -n "${ZSH_VERSION-}" ]; then
						__git_ps1_upstream_name="${__git_ps1_upstream_name//\%/%%}"
						if [ "$prompt_bang" = yes ]; then
							__git_ps1_upstream_name="${__git_ps1_upstream_name//\!/!!}"
						fi
					fi
					if [ "$pcmode" = yes ] && [ "$ps1_expanded" = yes ]; then
						upstream="$upstream \${__git_ps1_upstream_name}"
					else
						upstream="$upstream ${__git_ps1_upstream_name}"
						# not needed anymore; keep user's
						# environment clean
						unset __git_ps1_upstream_name
					fi
				fi
			fi
		fi
	fi
 
	local z="${GIT_PS1_STATESEPARATOR- }"
 
	b=${b##refs/heads/}
	# zsh expands % (and with PROMPT_BANG, !) in the prompt after any
	# parameter expansion, so these must be doubled to show up literally
	if [ -n "${ZSH_VERSION-}" ]; then
		b="${b//\%/%%}"
		if [ "$prompt_bang" = yes ]; then
			b="${b//\!/!!}"
		fi
	fi
	if [ "$pcmode" = yes ] && [ "$ps1_expanded" = yes ]; then
		__git_ps1_branch_name=$b
		b="\${__git_ps1_branch_name}"
	fi
 
	if [ -n "${GIT_PS1_SHOWCOLORHINTS-}" ]; then
		__naive_git_colorize
	fi
 
	local f="$h$i$s$p"
	local gitstring="$c$b${f:+$z$f}${sparse}$r${upstream}"
 
	if [ "$pcmode" = yes ]; then
		printf -v gitstring -- "$printf_format" "$gitstring"
		PS1="$ps1pc_start$gitstring$ps1pc_end"
	else
		printf -- "$printf_format" "$gitstring"
	fi
 
	return "$exit"
}
 
# __naive_git_eread <file> <var>: read the first line of <file> into <var>,
# without a trailing \r. fails if the file is unreadable, or (like read) if
# the line has no newline at the end; <var> is still set then.
__naive_git_eread ()
{
	test -r "$1" && IFS=$'\r\n' read -r "$2" < "$1"
}
 
# __naive_git_config <file>: pick the keys __naive_git_ps1 uses out of one
# config file. sets the caller's bare_repo, sparseCheckout, up_remote,
# up_merge and fetchspecs; reads its want_up, branch_name, LF and TAB.
# [core] comes first, so unless the upstream is wanted it stops at the first
# section after [core]. [:space:] includes \r, so CRLF files work (git
# treats \r as space too).
__naive_git_config ()
{
	local conf hdr subsection="" val seen_core=no
	# -l: lowercase. bash lowercases on assignment, zsh on expansion
	local -l section="" key lsub lval
	test -r "$1" || return 0
	while IFS= read -r conf 2>/dev/null || [ -n "$conf" ]; do
		conf="${conf#"${conf%%[![:space:]]*}"}"
		case "$conf" in
		""|[#\;]*)
			continue ;;
		\[*)
			hdr="${conf#\[}"
			subsection=""
			case "$hdr" in
			*\"*\"*) # [section "subsection"], subsection is case-sensitive
				subsection="${hdr#*\"}"
				subsection="${subsection%%\"*}"
				;;
			esac
			hdr="${hdr%%[]\"[:space:]]*}"
			case "$hdr" in
			*.*) # old style [section.subsection], lowercased by git
				lsub="${hdr#*.}"
				subsection="$lsub"
				hdr="${hdr%%.*}"
				;;
			esac
			section="$hdr"
			if [ "$section" = core ]; then
				seen_core=yes
			elif [ "$seen_core" = yes ] && [ "$want_up" = no ]; then
				break
			fi
			# a key may follow the header on the same line
			conf="${conf#*\]}"
			conf="${conf#"${conf%%[![:space:]]*}"}"
			case "$conf" in ""|[#\;]*) continue ;; esac
			;;
		esac
		key="${conf%%[=[:space:]]*}"
		case "$conf" in
		*=*)
			val="${conf#*=}"
			val="${val#"${val%%[![:space:]]*}"}"
			val="${val%%[[:space:]][#\;]*}"
			val="${val%"${val##*[![:space:]]}"}"
			case "$val" in \"*\") val="${val:1:${#val}-2}" ;; esac
			;;
		*)	val=true ;; # a bare key means true
		esac
		case "$section.$key" in
		core.bare|core.sparsecheckout)
			lval="$val"
			case "$lval" in false|no|off|0|"") val=false ;; *) val=true ;; esac
			if [ "$key" = bare ]; then
				bare_repo=$val
			else
				sparseCheckout=$val
			fi
			;;
		branch.remote)
			[ "$subsection" = "$branch_name" ] && up_remote="$val" ;;
		branch.merge)
			[ "$subsection" = "$branch_name" ] && up_merge="$val" ;;
		remote.fetch)
			fetchspecs="$fetchspecs$subsection$TAB$val$LF" ;;
		esac
	done < "$1"
	return 0
}
 
# __naive_git_colorize: color the caller's c, b, i and s, like git-prompt.sh.
# the escapes are wrapped in \001 / \002 (what \[ and \] turn into), so bash
# doesn't count them as visible width. GIT_PS1_COLOR_PRE / GIT_PS1_COLOR_POST
# replace the wrappers, as in git-prompt.sh.
__naive_git_colorize ()
{
	local c_red c_green c_lblue c_clear
	if [ -n "${ZSH_VERSION-}" ]; then
		# zsh knows these take no width
		c_red='%F{red}'
		c_green='%F{green}'
		c_lblue='%F{blue}'
		c_clear='%f'
	else
		local c_pre="${GIT_PS1_COLOR_PRE-$'\001'}"$'\e['
		local c_post="m${GIT_PS1_COLOR_POST-$'\002'}"
		c_red="${c_pre}31${c_post}"
		c_green="${c_pre}32${c_post}"
		c_lblue="${c_pre}1;34${c_post}"
		c_clear="${c_pre}0${c_post}"
	fi
	local branch_color="$c_green"
	if [ "$detached" = yes ]; then
		branch_color="$c_red"
	fi
	if [ -n "$c" ]; then
		c="$branch_color$c$c_clear"
	fi
	b="$branch_color$b$c_clear"
	if [ -n "$i" ]; then
		i="$c_green$i$c_clear"
	fi
	if [ -n "$s" ]; then
		s="$c_lblue$s$c_clear"
	fi
}
 
# __naive_git_ref <ref> <var>: set <var> to the object id <ref> points to,
# from the loose ref file or packed-refs. returns 1 if the ref doesn't exist.
# uses the caller's $common.
#
# packed-refs lookups are cached per shell until the file changes. a change
# is detected by comparing its mtime with a stamp file this shell writes
# (builtins can't read an mtime, but [ -nt ] compares two). the cache is
# trusted only while the stamp is strictly newer, so a change in the same
# timestamp tick as the stamp forces a re-read instead of going unnoticed.
# not reliable on FAT/exFAT, whose 2-second timestamps can make a newer
# packed-refs look older than the stamp. leaves one empty stamp file per
# shell in $TMPDIR (or /tmp).
declare -gA __naive_git_cache=()
__naive_git_cache_file=""
__naive_git_ref ()
{
	local __naive_sha="" __naive_line __naive_sorted=no
	local __naive_pr="$common/packed-refs"
	local __naive_stamp="${TMPDIR:-/tmp}/naive_git_ps1.$$"
	if [ -f "$common/$1" ]; then
		__naive_git_eread "$common/$1" __naive_sha
	elif [ -r "$__naive_pr" ]; then
		if [ "$__naive_git_cache_file" != "$__naive_pr" ] ||
		   ! [ "$__naive_stamp" -nt "$__naive_pr" ]; then
			__naive_git_cache=()
			__naive_git_cache_file="$__naive_pr"
			# written before reading, so a change made while reading
			# makes packed-refs newer and gets picked up next time
			# >| writes even with noclobber set
			{ : >| "$__naive_stamp"; } 2>/dev/null
		fi
		if [ -n "${__naive_git_cache[$1]+set}" ]; then
			__naive_sha="${__naive_git_cache[$1]}"
		else
			# packed-refs is sorted by ref name in byte order (its header
			# says "sorted"), so stop at the first ref past the one we
			# want. refs/heads and refs/remotes come before refs/tags, so
			# thousands of tags never get read. this needs a byte-order
			# comparison: bash's [ \> ] compares bytes but its [[ > ]] uses
			# the locale; zsh's [[ > ]] compares bytes and its [ has no >.
			while IFS= read -r __naive_line; do
				case "$__naive_line" in
				"# pack-refs with:"*" sorted"*)
					__naive_sorted=yes ;;
				"^"*)	# peeled tag line
					;;
				*" $1")
					__naive_sha="${__naive_line%% *}"
					break ;;
				*)
					if [ "$__naive_sorted" = yes ]; then
						if [ -n "${ZSH_VERSION-}" ]; then
							[[ "${__naive_line#* }" > "$1" ]] && break
						else
							[ "${__naive_line#* }" \> "$1" ] && break
						fi
					fi
					;;
				esac
			done < "$__naive_pr"
			__naive_git_cache[$1]="$__naive_sha"
		fi
	fi
	[ -n "$__naive_sha" ] || return 1
	printf -v "$2" %s "$__naive_sha"
}
