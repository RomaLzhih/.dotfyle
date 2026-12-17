" autoload/coc/source/path.vim -- file path completion, as a coc vim source
" (doc/coc-api.txt). coc finds it by this path on 'runtimepath'.
"
" Replaces coc's built-in `file` source, which 50-coc.vim switches off outside
" Windows. The built-in takes only the word characters before the `/` as a
" directory name, so `my-tools/` and `vimrc.d/` look for `tools/` and `d/`; it
" looks for a bare `scripts/` next to the file and in the cwd but not at the
" project root; it never lists hidden names; and it measures the name being
" typed from the keyword start, so after its menu closes `30-p` restarts at `p`
" and finds nothing.
"
" coc calls should_complete(), get_startcol() and complete() in turn; each
" parses the line up to the cursor.

function! coc#source#path#init() abort
  " `.` re-lists with the hidden names once a name starts with one.
  return {'shortcut': 'F', 'priority': 10, 'triggerCharacters': ['/', '.']}
endfunction

function! coc#source#path#should_complete(opt) abort
  return !empty(s:Context(a:opt))
endfunction

" Items replace the whole name after the last `/`, so `30-p` and `.v` match as
" typed, not from the keyword under the cursor.
function! coc#source#path#get_startcol(opt) abort
  return get(s:Context(a:opt), 'startcol', -1)
endfunction

function! coc#source#path#complete(opt, cb) abort
  let l:ctx = s:Context(a:opt)
  if empty(l:ctx)
    return a:cb([])
  endif
  " coc fuzzy-matches the keyword at the end of the name, and scores the part
  " before it (`30-`, `.`) only on items that start with it: filter on that
  " part here, or `30-p` would offer everything with a `p` in it.
  let l:fixed = substitute(l:ctx.name, '\k*$', '', '')
  " readdir(), not readdirex(): that one also looks up every entry's owner and
  " group, 97 ms of the 144 this first took on /usr/bin (2,982 entries).
  try
    let l:names = readdir(l:ctx.dir)
  catch
    return a:cb([])
  endtry
  if l:fixed[0] !=# '.'
    call filter(l:names, {_, n -> n[0] !=# '.'})
  endif
  if !empty(l:fixed)
    let l:names = matchfuzzy(l:names, l:fixed)
  endif
  " This runs in Vim, while you type: past 500 entries, plain names. The `/`
  " and the sort key cost ~13 us an entry, 40 ms on /usr/bin (a shebang), 7.5
  " without; coc keeps readdir()'s name order, then ranks by match.
  if len(l:names) > 500
    return a:cb(l:names)
  endif
  " Directories first, then files, each alphabetically (blink's order).
  let l:dir = l:ctx.dir
  call a:cb(map(l:names, {_, n -> isdirectory(l:dir . n)
        \ ? {'word': n, 'abbr': n . '/', 'sortText': '1' . tolower(n)}
        \ : {'word': n, 'sortText': '2' . tolower(n)}}))
endfunction

" A path ends, looking back from the cursor, at a blank, a quote, a bracket, or
" the punctuation around paths in code and URLs.
let s:path_tail = '[^[:space:]"''`()[\]{}<>,;|&=:*?!#\\]*$'

" {'dir': directory to list, ending in `/`, 'name': what is typed after its
" last `/`, 'startcol': byte column where that starts}, or {} for no path.
function! s:Context(opt) abort
  let l:pre = strpart(a:opt.line, 0, a:opt.colnr - 1)
  " Runs on every completion in every buffer: most lines stop here.
  if stridx(l:pre, '/') < 0
    return {}
  endif
  let l:path = matchstr(l:pre, s:path_tail)
  let l:slash = strridx(l:path, '/')
  " `//` is a URL or a comment.
  if l:slash < 0 || stridx(l:path, '//') >= 0
    return {}
  endif
  let l:before = strpart(l:pre, 0, len(l:pre) - len(l:path))
  let l:name = strpart(l:path, l:slash + 1)
  let l:dir = s:Directory(strpart(l:path, 0, l:slash + 1), l:name, l:before, a:opt.filepath)
  return empty(l:dir) ? {} : {'dir': l:dir, 'name': l:name, 'startcol': len(l:pre) - len(l:name)}
endfunction

" The directory that {head} (the path up to its last `/`) names, or ''.
function! s:Directory(head, name, before, filepath) abort
  let l:here = empty(a:filepath) ? getcwd() : fnamemodify(a:filepath, ':h')
  if a:head =~# '^\.\.\=/'
    return s:IfDir(l:here . '/' . a:head)
  elseif a:head =~# '^\~/'
    return s:IfDir(expand('~') . a:head[1:])
  elseif a:head =~# '^\$\w'
    return s:EnvDir(matchstr(a:head, '^\$\zs\w\+'), matchstr(a:head, '^\$\w\+\zs.*'))
  elseif a:head[0] ==# '/'
    " ${VAR}/x: the braces ended the path.
    let l:var = matchstr(a:before, '\${\zs\w\+\ze}$')
    if !empty(l:var)
      return s:EnvDir(l:var, a:head)
    endif
    " A lone `/` is division or a comment far more often than the root, which
    " lists after one more letter (/u -> usr/); `</`, `)/` and `2 /` are tags
    " and maths.
    if (a:head ==# '/' && empty(a:name)) || a:before =~# '<$\|[0-9)\]}]\s*$'
      return ''
    endif
    return s:IfDir(a:head)
  endif
  " A bare `scripts/`: next to the file, else at the project root, else in the
  " cwd -- the cwd is wherever Vim was started, so it is the weakest guess.
  if isdirectory(l:here . '/' . a:head)
    return l:here . '/' . a:head
  endif
  let l:root = s:ProjectRoot(l:here)
  if !empty(l:root) && isdirectory(l:root . '/' . a:head)
    return l:root . '/' . a:head
  endif
  return s:IfDir(getcwd() . '/' . a:head)
endfunction

function! s:IfDir(path) abort
  return isdirectory(a:path) ? a:path : ''
endfunction

function! s:EnvDir(var, rest) abort
  let l:value = getenv(a:var)
  return empty(l:value) ? '' : s:IfDir(l:value . a:rest)
endfunction

" The nearest directory at or above {dir} holding .git (a file in a worktree),
" .hg or .sl (Sapling), or ''.
function! s:ProjectRoot(dir) abort
  let l:dir = a:dir
  while 1
    if isdirectory(l:dir . '/.git') || filereadable(l:dir . '/.git')
          \ || isdirectory(l:dir . '/.hg') || isdirectory(l:dir . '/.sl')
      return l:dir
    endif
    let l:up = fnamemodify(l:dir, ':h')
    if l:up ==# l:dir
      return ''
    endif
    let l:dir = l:up
  endwhile
endfunction
