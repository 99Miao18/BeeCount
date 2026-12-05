#!/usr/bin/env python3
"""对照上游 TNT-Likely/BeeCount 的 main，看定制分支合到哪了。

为什么需要它：定制分支 `custom-ledger-categories` 不是 fork 出来的平行分支，而是
「基线 + 一批手工合并的上游提交」。`git log` 只能看到我们的提交，看不到「上游这
一条到底合没合」，于是出现过「明明 12-01 就合过 #660，12-03 又当成待办评估一遍」。

判定方式不靠提交号、不靠人工台账，而是**内容哈希**：GitHub API 能给出某个提交对
每个文件的 blob sha，git 的 blob sha 就是内容哈希 —— 直接和我们 `HEAD` 里同路径的
blob 比，相等即「这个文件的改动已经在树里了」。所以：

    某提交 = 全部文件一致        -> 已合（merged）
             部分一致 / 部分不同  -> 部分合过（merged+modified，我们改回去了或改了别处）
             全不一致且文件都存在 -> 未合（missing）
             我们根本没有这些文件 -> 未合（missing）

用法（在仓库根目录）：

    python tool/custom/upstream_status.py                # 默认看最近 40 条
    python tool/custom/upstream_status.py --limit 100
    python tool/custom/upstream_status.py --since 2026-11-25

Token：走 `git credential fill`（和推送脚本同一套），只读，不需要额外配置。
注意本机 git 协议 SSL 不通，所以这里全部用 https API，不做 git fetch。
"""
import json
import subprocess
import sys
import time
import urllib.request

UPSTREAM = 'TNT-Likely/BeeCount'
API = 'https://api.github.com'


def token():
    out = subprocess.run(
        ['git', 'credential', 'fill'],
        input=b'protocol=https\nhost=github.com\n\n',
        capture_output=True).stdout.decode('utf-8', 'replace')
    for line in out.splitlines():
        if line.startswith('password='):
            return line.split('=', 1)[1].strip()
    sys.exit('拿不到 GitHub token（git credential fill 失败）')


def get(path, tok, tries=3):
    for i in range(tries):
        try:
            req = urllib.request.Request(
                API + path,
                headers={'Authorization': 'Bearer ' + tok,
                         'Accept': 'application/vnd.github+json'})
            return json.load(urllib.request.urlopen(req, timeout=45))
        except Exception:
            if i == tries - 1:
                raise
            time.sleep(2)


def head_blobs():
    """HEAD 里所有文件的 {path: blob sha}。"""
    out = subprocess.run(['git', 'ls-tree', '-r', 'HEAD'],
                         capture_output=True, text=True).stdout
    table = {}
    for line in out.splitlines():
        meta, path = line.split('\t', 1)
        table[path] = meta.split()[2]
    return table


def main():
    limit = 40
    since = None
    args = sys.argv[1:]
    for i, a in enumerate(args):
        if a == '--limit' and i + 1 < len(args):
            limit = int(args[i + 1])
        if a == '--since' and i + 1 < len(args):
            since = args[i + 1]

    tok = token()
    upstream_main = get('/repos/%s/branches/main' % UPSTREAM, tok)['commit']
    commits = get('/repos/%s/commits?sha=main&per_page=%d' % (UPSTREAM, limit), tok)
    ours = head_blobs()

    print('上游 main: %s  %s' % (upstream_main['sha'][:8],
                                upstream_main['commit']['committer']['date']))
    print('我方 HEAD: %s' % subprocess.run(
        ['git', 'rev-parse', '--short', 'HEAD'],
        capture_output=True, text=True).stdout.strip())
    print()
    fmt = '%-10s %-12s %5s %5s %5s   %s'
    print(fmt % ('sha', 'date', 'files', 'same', 'diff', 'status  标题'))
    counts = {'merged': 0, 'partial': 0, 'missing': 0}
    rows = []
    for c in commits:
        date = c['commit']['committer']['date'][:10]
        if since and date < since:
            break
        d = get('/repos/%s/commits/%s' % (UPSTREAM, c['sha']), tok)
        files = d.get('files', [])
        same = diff = missing = 0
        for f in files:
            p = f['filename']
            if p not in ours:
                missing += 1
            elif ours[p] == f.get('sha'):
                same += 1
            else:
                diff += 1
        if files and same == len(files):
            status = 'merged'
        elif same and missing == 0:
            status = 'partial'
        elif same:
            status = 'partial'
        else:
            status = 'missing'
        counts[status] += 1
        title = c['commit']['message'].splitlines()[0][:56]
        rows.append((status, c['sha'][:8], date, len(files), same, diff, title))
    for status, sha, date, n, same, diff, title in reversed(rows):
        print(fmt % (sha, date, n, same, diff, '%-9s%s' % (status, title)))
    print()
    print('已合 %d / 部分 %d / 未合 %d' % (
        counts['merged'], counts['partial'], counts['missing']))

    print()
    print('提示：')
    print('  merged  = 上游这条的内容已经全在树里，别再评估一遍')
    print('  partial = 合过但被我们改过（定制取舍），看 CUSTOM_MERGES.md 的说明')
    print('  missing = 真的还没合，评估前先看台账里有没有「决定不合并」')


if __name__ == '__main__':
    main()
