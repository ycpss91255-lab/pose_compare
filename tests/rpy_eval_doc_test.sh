#!/bin/sh
# Checks the coverage of doc/rpy-evaluation.md (pose_compare#1, rpy 評估草稿).
# Run: docker run --rm -v "$PWD":/ws -w /ws alpine:3.20 sh tests/rpy_eval_doc_test.sh
# POSIX sh + busybox grep/awk only.

DOC="${DOC:-doc/rpy-evaluation.md}"
failures=0

fail() {
	echo "FAIL: $*"
	failures=$((failures + 1))
}

has_heading() {
	grep -qxF "## $1" "$DOC"
}

# Print the body of section "## <title>" (up to the next "## " heading).
section() {
	awk -v want="## $1" '
		/^## / { insec = ($0 == want); next }
		insec { print }
	' "$DOC"
}

# require_in_section <title> <fixed string>...
require_in_section() {
	title="$1"
	shift
	if ! has_heading "$title"; then
		fail "missing heading '## $title'"
		return
	fi
	for s in "$@"; do
		section "$title" | grep -qF "$s" ||
			fail "section '## $title' does not mention '$s'"
	done
}

# --- 0. file exists -------------------------------------------------------
if [ ! -f "$DOC" ]; then
	fail "$DOC does not exist"
	echo "FAILED: $failures check(s) failed"
	exit 1
fi

# --- 1. 背景與前提 --------------------------------------------------------
require_in_section '背景與前提' 'D24' 'D25' 'D28' 'object_pose#1'

# --- 2. 現有輸入能得到的朝向資訊 ------------------------------------------
require_in_section '現有輸入能得到的朝向資訊' '法向量' '自由度'
if has_heading '現有輸入能得到的朝向資訊'; then
	section '現有輸入能得到的朝向資訊' | grep -qE '(2|兩|二) ?個自由度' ||
		fail "section '## 現有輸入能得到的朝向資訊' does not state a single plane normal fixes 2 個自由度"
fi

# --- 3. 比對 rpy 需要的額外資訊 -------------------------------------------
require_in_section '比對 rpy 需要的額外資訊' \
	'第二個平面' '邊緣' '3D 模型' '算法層' '應用層' 'D25'

# --- 4. 誤差來源與可接受範圍 ----------------------------------------------
require_in_section '誤差來源與可接受範圍' '深度雜訊' '平面擬合' '外參'

# --- 5. 表示法 ------------------------------------------------------------
require_in_section '表示法' '歐拉角' '萬向鎖' '跳變' '四元數' '旋轉矩陣' '測地'

# --- 6. 選項與取捨 (at least two options as ### subheadings) --------------
if ! has_heading '選項與取捨'; then
	fail "missing heading '## 選項與取捨'"
else
	n=$(section '選項與取捨' | grep -c '^### ')
	[ "$n" -ge 2 ] ||
		fail "section '## 選項與取捨' has $n option(s) as '### ' subheadings, need at least 2"
fi

# --- 7. 待使用者決定, no final conclusion ---------------------------------
has_heading '待使用者決定' || fail "missing heading '## 待使用者決定'"
for s in '結論：' '結論:'; do
	if grep -qF "$s" "$DOC"; then
		fail "document contains conclusive wording '$s' (draft must not decide)"
	fi
done
# 「已定案」 is allowed only in 背景與前提 (quoting settled D decisions).
if awk '
	/^## / { inbg = ($0 == "## 背景與前提") }
	!inbg && index($0, "已定案") { found = 1 }
	END { exit !found }
' "$DOC"; then
	fail "document contains '已定案' outside '## 背景與前提' (draft must not decide)"
fi

# --- result ---------------------------------------------------------------
if [ "$failures" -ne 0 ]; then
	echo "FAILED: $failures check(s) failed"
	exit 1
fi
echo "PASS"
