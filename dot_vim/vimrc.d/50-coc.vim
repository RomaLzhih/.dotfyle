" 50-coc.vim -- coc.nvim (completion, diagnostics, goto), the peek-definition
" popup, and vim-signify's git/Sapling signs.

set nobackup
set nowritebackup
set cmdheight=1
set updatetime=300
set shortmess+=c
if has("nvim-0.5.0") || has("patch-8.1.1564")
    " No signcolumn=yes:N in this build, so one always-on column; marks and
    " diagnostics win the slot over VCS signs via g:signify_priority below.
    set signcolumn=yes
else
    set signcolumn=yes
endif

" ---- vim-signify: VCS signs from the real diff (replaces coc-git) ----
" 'hg' drives Sapling working copies like fbsource, so signs follow `sl diff`.
" g:signify_vcs_list is dead upstream; g:signify_skip is the supported knob, and
" without it the backend list is every installed VCS, not the two intended.
let g:signify_skip = { 'vcs': { 'allow': ['git', 'hg'] } }
" Stay below vim-signature marks, vim-bookmarks and coc diagnostics (all
" priority 10) so they show on a changed line; a hunk sign is the least
" informative thing that can occupy the single signcolumn slot.
let g:signify_priority = 5

" git/hg emit no diff for untracked files, so a wrapper renders them all-added,
" matching coc-git. See ~/.vim/bin/sy-diff.sh
let g:signify_vcs_cmds = {
      \ 'git': expand('~/.vim/bin/sy-diff.sh') . ' git %f',
      \ 'hg':  expand('~/.vim/bin/sy-diff.sh') . ' hg %f',
      \ }

" coc-git's icons.
let g:signify_sign_add               = '+'
let g:signify_sign_change            = '~'
let g:signify_sign_delete            = '_'
let g:signify_sign_delete_first_line = '‾'
let g:signify_sign_change_delete     = '≃'
let g:signify_sign_show_count        = 0   " no trailing hunk count, like coc-git

" Drop signify's CursorHoldI refresh, keep the normal-mode one. On a &modified
" buffer that refresh writes the WHOLE buffer synchronously before diffing --
" 1.6ms on fork.c, 6.8ms on verifier.c -- every 300ms pause while typing.
" Trade-off: signs for lines you are typing land after <Esc>, or on write.
augroup vimrc_signify
  autocmd!
  autocmd User SignifyAutocmds autocmd! signify CursorHoldI
augroup END

" Dark icon on an accent background; re-applied on :colorscheme.
function! s:SignifyGitSignStyle() abort
  highlight SignifySignAdd             guifg=#282828 guibg=#b8bb26 ctermfg=235 ctermbg=142
  highlight SignifySignChange          guifg=#282828 guibg=#8ec07c ctermfg=235 ctermbg=108
  highlight SignifySignChangeDelete    guifg=#282828 guibg=#d3869b ctermfg=235 ctermbg=175
  highlight SignifySignDelete          guifg=#282828 guibg=#fb4934 ctermfg=235 ctermbg=167
  highlight SignifySignDeleteFirstLine guifg=#282828 guibg=#fb4934 ctermfg=235 ctermbg=167
endfunction
augroup SignifyGitSignStyle
  autocmd!
  autocmd ColorScheme * call s:SignifyGitSignStyle()
augroup END
call s:SignifyGitSignStyle()

" ---- completion ----
" Paths complete from autoload/coc/source/path.vim, which replaces coc's own
" `file` source (its header says why). Windows keeps the built-in: it knows `\`
" and drive letters, and the replacement has never run there. Set here because
" coc-settings.json cannot test the OS; coc reads this once, when it starts.
let g:coc_user_config = extend(get(g:, 'coc_user_config', {}), {
      \ 'coc.source.file.enable': has('win32') ? v:true : v:false,
      \ 'coc.source.path.enable': has('win32') ? v:false : v:true,
      \ })
inoremap <silent><expr> <C-x> coc#pum#visible() ? coc#pum#cancel() : "\<C-x>"
inoremap <expr><S-TAB> pumvisible() ? "\<C-p>" : "\<C-h>"
inoremap <silent><expr> <TAB>
      \ coc#pum#visible() ? coc#pum#next(1) : "\<Tab>"
let g:coc_snippet_prev = '<C-p>'
let g:coc_snippet_next = '<C-n>'
inoremap <silent><expr> <CR> coc#pum#visible() ? coc#_select_confirm() : "\<CR>"

" ---- navigation ----
" ]d/[d = git hunks (signify); ]e/[e = diagnostics.
nmap <silent> ]d <plug>(signify-next-hunk)
nmap <silent> [d <plug>(signify-prev-hunk)
nmap <silent> [e <Plug>(coc-diagnostic-prev)
nmap <silent> ]e <Plug>(coc-diagnostic-next)

" LSP locations are file:// URIs. On Windows the path keeps a slash before the
" drive (file:///D:/x -> /D:/x), which Vim reads as a folder on the current
" drive, D:\D:\x. No such file exists, so gd opened an empty buffer and peek
" could not read it. Backslashes too: fnamemodify(':p') keeps forward slashes,
" so s:IsCurrentFile() would never match the buffer's own name.
function! s:UriToFile(uri) abort
  let l:file = substitute(a:uri, '^file://', '', '')
  let l:file = substitute(l:file, '%\(\x\x\)', '\=nr2char(str2nr(submatch(1), 16))', 'g')
  if has('win32')
    let l:file = tr(substitute(l:file, '^/\ze\a:', '', ''), '/', '\')
  endif
  return l:file
endfunction

" Windows file names ignore case, so texlab's D:\x and a buffer opened as d:\x
" are one file. A missed match makes gd :edit the current buffer: E37 if modified.
function! s:IsCurrentFile(file) abort
  let l:full = fnamemodify(a:file, ':p')
  return has('win32') ? l:full ==? expand('%:p') : l:full ==# expand('%:p')
endfunction

" Own gd: coc#util#jump()'s fast path does a name-based `:b`, which returns -1 for
" a file already open under a symlinked name (common in fbsource), so coc's gd
" fails to jump there. This uses definitions + :edit and records the jumplist.
function! s:GotoDefinition() abort
  try
    let l:defs = CocAction('definitions')
  catch
    return
  endtry
  " 0 or multiple results: defer to coc's own picker/message.
  if type(l:defs) != type([]) || len(l:defs) != 1
    call CocActionAsync('jumpDefinition')
    return
  endif
  let l:loc = l:defs[0]
  let l:uri = get(l:loc, 'uri', get(l:loc, 'targetUri', ''))
  let l:range = get(l:loc, 'range', get(l:loc, 'targetRange', {}))
  if empty(l:uri) || empty(l:range)
    call CocActionAsync('jumpDefinition')
    return
  endif
  let l:file = s:UriToFile(l:uri)
  let l:line = get(l:range.start, 'line', 0) + 1
  let l:char = get(l:range.start, 'character', 0)
  if s:IsCurrentFile(l:file)
    execute 'normal! ' . l:line . 'G'
  else
    execute 'edit +' . l:line . ' ' . fnameescape(l:file)
  endif
  let l:cur = getline(l:line)
  let l:col = l:char + 1
  if !empty(l:cur)
    try | let l:col = coc#string#byte_index(l:cur, l:char) + 1 | catch | endtry
  endif
  call cursor(l:line, l:col)
  normal! zz
endfunction
nnoremap <silent> gd :call <SID>GotoDefinition()<CR>
nnoremap <silent><nowait> <leader>pd  :call <SID>PeekDefinition()<CR>
nmap <silent> gt <Plug>(coc-type-definition)
nmap <silent> gi <Plug>(coc-implementation)
nmap <silent> gr <Plug>(coc-references)

" ---- peek definition ----
" Read-only popup: j/k, <C-d>/<C-u>, gg/G scroll; o jumps; q/<Esc> closes.
" The current-line marker is a matchaddpos(), not the popup's 'cursorline': that
" uses PmenuSel (fg+bg) and would overwrite syntax/semantic colours, whereas a
" match layers UNDER syntax so only the background changes.
" The colour is derived from the theme -- first candidate with a background that
" clashes with neither the popup body (Normal) nor its scrollbar.
function! s:PeekHl() abort
  " 'Normal' because popup_create() below passes highlight=Normal, so the popup
  " reads as an ordinary buffer rather than a Pmenu slab. CursorLine then wins,
  " which is what a real buffer shows. PmenuThumb/Sbar stay: the scrollbar uses them.
  let l:avoid = []
  for l:g in ['Normal', 'PmenuThumb', 'PmenuSbar']
    let l:aid = synIDtrans(hlID(l:g))
    if l:aid
      call add(l:avoid, [synIDattr(l:aid, 'bg#', 'gui'), synIDattr(l:aid, 'bg', 'cterm')])
    endif
  endfor
  let l:gui = ''
  let l:cterm = ''
  for l:cand in ['CursorLine', 'Visual', 'PmenuSel', 'ColorColumn', 'CursorColumn', 'Search']
    let l:id = synIDtrans(hlID(l:cand))
    if l:id == 0
      continue
    endif
    let l:bg = synIDattr(l:id, 'bg#', 'gui')
    let l:bc = synIDattr(l:id, 'bg', 'cterm')
    if empty(l:bg) && empty(l:bc)
      continue
    endif
    let l:clash = 0
    for [l:ag, l:ac] in l:avoid
      if (!empty(l:bg) && l:bg ==? l:ag) || (empty(l:bg) && !empty(l:bc) && l:bc ==? l:ac)
        let l:clash = 1
        break
      endif
    endfor
    if !l:clash
      let l:gui = l:bg
      let l:cterm = l:bc
      break
    endif
  endfor
  if empty(l:gui) && empty(l:cterm)
    " No distinct background in this theme -- reverse works everywhere.
    highlight PeekCursorLine gui=reverse cterm=reverse
    return
  endif
  execute 'hi! PeekCursorLine guifg=NONE ctermfg=NONE gui=NONE cterm=NONE'
        \ . (empty(l:gui) ? '' : ' guibg=' . l:gui)
        \ . (empty(l:cterm) ? '' : ' ctermbg=' . l:cterm)
endfunction
augroup PeekCursorLineHl
  autocmd!
  autocmd ColorScheme * call s:PeekHl()
augroup END
call s:PeekHl()

" Only re-mark when the line actually changed; the redundant clearmatches() and
" redraw on every keypress is the scrolling lag over a remote terminal.
function! s:PeekMark(winid) abort
  let l:cur = line('.', a:winid)
  if get(s:, 'peek_marked_line', -1) ==# l:cur
    return
  endif
  let s:peek_marked_line = l:cur
  call win_execute(a:winid, 'silent! call clearmatches() | call matchaddpos("PeekCursorLine", [' . l:cur . '])')
endfunction

function! s:PeekFilter(winid, key) abort
  if a:key ==# 'q' || a:key ==# "\<Esc>"
    call popup_close(a:winid)
    return 1
  elseif a:key ==# 'o'
    call popup_close(a:winid)
    if get(s:, 'peek_file', '') !=# ''
      if !s:IsCurrentFile(s:peek_file) && filereadable(s:peek_file)
        execute 'edit ' . fnameescape(s:peek_file)
      endif
      call cursor(s:peek_line, s:peek_col)
      normal! zz
    endif
    return 1
  elseif a:key ==# 'j' || a:key ==# "\<Down>"
    call win_execute(a:winid, "normal! \<C-e>")
  elseif a:key ==# 'k' || a:key ==# "\<Up>"
    call win_execute(a:winid, "normal! \<C-y>")
  elseif a:key ==# "\<C-d>" || a:key ==# "\<C-f>"
    call win_execute(a:winid, "normal! \<C-d>")
  elseif a:key ==# "\<C-u>" || a:key ==# "\<C-b>"
    call win_execute(a:winid, "normal! \<C-u>")
  elseif a:key ==# 'g'
    call win_execute(a:winid, 'normal! gg')
  elseif a:key ==# 'G'
    call win_execute(a:winid, 'normal! G')
  else
    " Swallow everything else so a stray key can't dismiss the float.
    return 1
  endif
  call s:PeekMark(a:winid)
  return 1
endfunction

function! s:PeekDefinition() abort
  try
    let l:defs = CocAction('definitions')
  catch
    echohl WarningMsg | echom 'Peek: coc not ready' | echohl None
    return
  endtry
  if type(l:defs) != type([]) || empty(l:defs)
    echohl WarningMsg | echom 'Peek: no definition found' | echohl None
    return
  endif
  let l:loc = l:defs[0]
  let l:uri = get(l:loc, 'uri', get(l:loc, 'targetUri', ''))
  let l:range = get(l:loc, 'range', get(l:loc, 'targetRange', {}))
  if empty(l:uri) || empty(l:range)
    echohl WarningMsg | echom 'Peek: malformed location' | echohl None
    return
  endif
  let l:file = s:UriToFile(l:uri)
  " Live buffer if open (unsaved edits), else disk.
  let l:bnr = bufnr(l:file)
  if l:bnr > 0 && bufloaded(l:bnr)
    let l:all = getbufline(l:bnr, 1, '$')
  elseif filereadable(l:file)
    let l:all = readfile(l:file)
  else
    echohl WarningMsg | echom 'Peek: cannot read ' . l:file | echohl None
    return
  endif
  " A bounded window, not the whole file: a large buffer positioned deep re-parses
  " syntax on the first jump into an unhighlighted region, which is the visible lag.
  let l:start = get(l:range.start, 'line', 0)
  let l:before = 200
  let l:after  = 500
  let l:winstart = max([l:start - l:before, 0])
  let l:winend   = min([l:start + l:after, len(l:all) - 1])
  let l:content  = l:all[l:winstart : l:winend]
  let l:def_in_popup = l:start - l:winstart + 1
  let l:ft = &filetype
  " Remembered so the popup's `o` can jump there.
  let s:peek_file = l:file
  let s:peek_line = l:start + 1
  let s:peek_col  = get(l:range.start, 'character', 0) + 1
  " Sized against the SCREEN and centred on it, not against the current window.
  " Peek is an overlay, but keying off winwidth() made it collapse exactly when
  " you need it -- on a 200-column screen: 156 cols in a single window, but 76 in
  " a vsplit and 48 in three columns, which is too narrow to read code in.
  " Override with g:peek_width / g:peek_height (fractions of the screen).
  " border + padding cost 4 cols / 2 rows, subtracted below.
  let l:avail_w = &columns
  let l:avail_h = &lines - &cmdheight - 1
  let l:tw   = float2nr(l:avail_w * get(g:, 'peek_width', 0.9))
  let l:th   = float2nr(l:avail_h * get(g:, 'peek_height', 0.7))
  " The 40x3 floor is clamped to the screen, or it overflows a small terminal.
  let l:cw   = min([max([40, l:tw - 4]), l:avail_w - 4])
  let l:ch   = min([max([3,  l:th - 2]), l:avail_h - 2])
  " Centre on the REAL extent (content + 2 border + 2 padding), not on the
  " requested size -- they differ once the clamp above bites.
  let l:full_w = l:cw + 4
  let l:full_h = l:ch + 2
  let l:winid = popup_create(l:content, {
        \ 'line': max([1, (l:avail_h - l:full_h) / 2 + 1]),
        \ 'col':  max([1, (l:avail_w - l:full_w) / 2 + 1]),
        \ 'title': ' ' . fnamemodify(l:file, ':t') . ':' . (l:start + 1) . '  (o open, q quit) ',
        \ 'border': [],
        \ 'padding': [0, 1, 0, 1],
        \ 'highlight': 'Normal',
        \ 'borderhighlight': ['Comment'],
        \ 'minheight': 3,
        \ 'maxheight': l:ch,
        \ 'minwidth': l:cw,
        \ 'maxwidth': l:cw,
        \ 'scrollbar': 1,
        \ 'mapping': 0,
        \ 'filtermode': 'n',
        \ 'filter': function('s:PeekFilter'),
        \ })
  if l:winid > 0
    " Show a few lines of context above the definition rather than pinning it to
    " the top; clamped for definitions near the start of the file.
    let l:above = min([get(g:, 'peek_context_above', 3), l:def_in_popup - 1])
    call win_execute(l:winid, 'setlocal scrolloff=0')
    " The popup wraps (popup_create defaults to wrap=1) but starts continuation lines
    " at column 0, so a long statement nested three levels deep reads as top-level --
    " the indentation looks broken. 'breakindent' carries the indent onto the wrap;
    " 'showbreak' keeps a continuation distinguishable from a real line at that
    " depth, and 'sbr' puts the marker before the carried indent rather than after.
    " 'linebreak' stops the split landing mid-identifier, as nvim does (which never
    " hits this because LazyVim sets nowrap).
    call win_execute(l:winid, 'setlocal breakindent linebreak '
          \ . 'breakindentopt=sbr showbreak=' . escape(get(g:, 'peek_showbreak', '> '), ' \\|"'))
    call win_execute(l:winid, printf('call winrestview({"lnum": %d, "col": 0, "topline": %d})',
          \ l:def_in_popup, l:def_in_popup - l:above))
    if !empty(l:ft)
      call win_execute(l:winid, 'setlocal filetype=' . l:ft)
    endif
    " Tab width comes from the buffer the definition lives in. A popup buffer starts
    " at Vim's DEFAULTS, not the global values -- ts=8, not the ts=4 from 10- -- and
    " sleuth skips buftype=popup, so a tab-indented file peeked at twice the width
    " the editor shows it. After 'filetype', since an ftplugin may set 'tabstop'.
    " An unloaded target falls back to the current buffer: almost always the same
    " project, so the same style. noautocmd: OptionSet tabstop would run indentLine's
    " setup in the popup (conceallevel=2, guides spaced by the popup's default sw=8)
    " and context.vim's update.
    let l:src = l:bnr > 0 && bufloaded(l:bnr) ? l:bnr : bufnr('%')
    call win_execute(l:winid, 'noautocmd setlocal tabstop=' . getbufvar(l:src, '&tabstop')
          \ . (exists('+vartabstop') ? ' vartabstop=' . getbufvar(l:src, '&vartabstop') : ''))
    let s:peek_marked_line = -1
    call s:PeekMark(l:winid)
  endif
endfunction

" ---- documentation, actions, text objects ----
nnoremap <silent> K :call <SID>show_documentation()<CR>
let g:coc_global_extensions = ['coc-clangd', 'coc-sh', 'coc-diagnostic', 'coc-highlight', 'coc-rust-analyzer', 'coc-yank']

function! s:show_documentation()
    if (index(['vim','help'], &filetype) >= 0)
        execute 'h '.expand('<cword>')
    elseif (coc#rpc#ready())
        call CocActionAsync('doHover')
    else
        execute '!' . &keywordprg . " " . expand('<cword>')
    endif
endfunction

augroup vimrc_coc_extra
  autocmd!
  " Skipped on big buffers (b:big_file from 10-options.vim). The dispatch is async
  " and ~0.006ms; what this avoids is the server lookup and highlight application.
  autocmd CursorHold * if !get(b:, 'big_file', 0) | silent call CocActionAsync('highlight') | endif
augroup END

nmap <leader>rn <Plug>(coc-rename)
nmap <leader>il :CocCommand document.toggleInlayHint <CR>
nmap <leader>ic :call CocAction('showIncomingCalls') <CR>
nmap <leader>oc :call CocAction('showOutgoingCalls') <CR>
" ---- close a call tree after jumping to an entry ----
" Call trees only. The outline shares the 'coctree' filetype but is a pinned
" sidebar, so the two are told apart by their header line: 'INCOMING CALLS' /
" 'OUTGOING CALLS' against 'OUTLINE ...'.
" coc owns the tree's <CR>. It installs a buffer-local map over RPC carrying a
" per-buffer id, 'local-<n>-n-<base64 of the key>', so the id is read back out
" of the mapping and re-fired here rather than hardcoded -- <n> changes per
" buffer. Armed from BufEnter, not FileType: coc has not registered the keymap
" when FileType fires, and the tree takes focus as it opens, so BufEnter always
" beats the first <CR>.
function! s:CocTreeArmClose() abort
  if &filetype !=# 'coctree' || get(b:, 'coctree_close_armed', 0)
    return
  endif
  if getline(1) !~# '^\%(INCOMING\|OUTGOING\) CALLS'
    return
  endif
  " maparg() hands back the rhs in key notation, so the separators are the literal
  " text '<space>', not spaces:
  "   :<C-U>call<space>coc#rpc#notify('doKeymap',<space>['local-2-n-...'])<CR>
  " Hence a non-greedy gap rather than \s*. Single-quoted so the backslashes
  " survive: a double-quoted Vim string drops unrecognised escapes.
  let l:id = matchstr(get(maparg('<CR>', 'n', 0, 1), 'rhs', ''),
        \ 'doKeymap''.\{-}\[''\zs[^'']\+')
  if l:id ==# ''
    return
  endif
  let b:coctree_cr_id = l:id
  let b:coctree_close_armed = 1
  nnoremap <silent><nowait><buffer> <CR> :call <SID>CocTreeJumpClose()<CR>
endfunction

" coc registers the tree's keymaps over RPC, so they are not there yet when
" FileType fires -- and because the tree takes focus as it opens, BufEnter does
" not come round a second time to catch them. Hence a retry, which also waits out
" the header line being filled in. Stops as soon as it arms, when focus leaves
" the tree, or after ~2s.
function! s:CocTreeArmRetry(buf, tries, timer) abort
  if bufnr('%') !=# a:buf || get(b:, 'coctree_close_armed', 0)
    return
  endif
  call s:CocTreeArmClose()
  if !get(b:, 'coctree_close_armed', 0) && a:tries < 20
    call timer_start(100, function('s:CocTreeArmRetry', [a:buf, a:tries + 1]))
  endif
endfunction

" The jump is asynchronous and lands in the other window (measured well under
" 200ms), so the close waits for focus to actually leave the tree. Closing right
" after the notify races it, and the location opens into the freed space instead.
function! s:CocTreeJumpClose() abort
  let l:tree = win_getid()
  call coc#rpc#notify('doKeymap', [b:coctree_cr_id])
  call timer_start(50, function('s:CocTreeCloseWhenLeft', [l:tree, 0]))
endfunction

function! s:CocTreeCloseWhenLeft(tree, tries, timer) abort
  if win_getid() ==# a:tree
    " still in the tree: the jump has not landed. ~2s of retries, then give up
    " rather than close a window the user has gone back to on purpose.
    if a:tries < 40
      call timer_start(50, function('s:CocTreeCloseWhenLeft', [a:tree, a:tries + 1]))
    endif
    return
  endif
  let l:nr = win_id2win(a:tree)
  if l:nr > 0
    execute l:nr . 'close'
  endif
endfunction

" NOTE: no `autocmd!` -- it would wipe the CursorHold entry above.
augroup vimrc_coc_extra
  autocmd FileType coctree nnoremap <silent><buffer> q :close<CR>
  " One symbol per line in a narrow split, so wrapping breaks the tree indent.
  " Here rather than 10-'s nowrap list because coc's hover windows are prose.
  autocmd FileType coctree setlocal nowrap
  autocmd BufEnter * call s:CocTreeArmClose()
  autocmd FileType coctree call timer_start(100,
        \ function('s:CocTreeArmRetry', [bufnr('%'), 0]))
augroup END

augroup mygroup
    autocmd!
    autocmd FileType typescript,json setl formatexpr=CocAction('formatSelected')
    autocmd User CocJumpPlaceholder call CocActionAsync('showSignatureHelp')
augroup end

nmap <leader>ca  <Plug>(coc-codeaction)
nmap <leader>qf  <Plug>(coc-fix-current)

" Function/class text objects. Needs documentSymbol support from the server.
" NOTE: 55-textobjects.vim re-maps all four of these through a guard so they warn
" instead of throwing in buffers with no documentSymbol provider. These four lines
" are what it wraps; keep the kinds in sync if you change them.
xmap if <Plug>(coc-funcobj-i)
omap if <Plug>(coc-funcobj-i)
xmap af <Plug>(coc-funcobj-a)
omap af <Plug>(coc-funcobj-a)
xmap ic <Plug>(coc-classobj-i)
omap ic <Plug>(coc-classobj-i)
xmap ac <Plug>(coc-classobj-a)
omap ac <Plug>(coc-classobj-a)
xmap . <Plug>(coc-range-select)
omap . <Plug>(coc-range-select)

command! -nargs=0 Format :call CocAction('format')
" <leader>fm matches nvim's conform binding; it displaced fzf's :Marks, which
" moved to <leader>fk (50- is sourced after 30-, so both would have collided).
" Formatting goes through the LSP, so clangd picks up the repo's .clang-format.
nnoremap <silent> <leader>fm :Format<CR>
xmap     <silent> <leader>fm <Plug>(coc-format-selected)
command! -nargs=0 Inspect :CocCommand semanticTokens.inspect
command! -nargs=? Fold :call     CocAction('fold', <f-args>)
command! -nargs=0 OR   :call     CocAction('runCommand', 'editor.action.organizeImport')

set statusline^=%{coc#status()}%{get(b:,'coc_current_function','')}

" ---- CocList ----
nnoremap <silent><nowait> <space>sbd  :<C-u>CocList diagnostics<cr>
nnoremap <silent><nowait> <Leader>fu  :<C-u>CocList outline<cr>
" Yank ring (nvim's yanky.nvim equivalent), persists across Vim instances.
" vim-peekaboo still shows the live registers; this is the history they overwrote.
nnoremap <silent><nowait> <Leader>yk  :<C-u>CocList yank<cr>

" Persistent outline sidebar (nvim's outline.nvim equivalent).
" Toggled by checking for the window: the docs say hideOutline throws when there
" is nothing to close, but here it returns normally, so a try/catch never shows.
" Geometry/sort live in ~/.vim/coc-settings.json.
" Caveat: the call trees share the 'coctree' filetype, so with one of those open
" this hides that instead. On <leader>ot because Alt is unusable in terminal Vim.
function! s:HasCocTree() abort
  for l:w in range(1, winnr('$'))
    if getbufvar(winbufnr(l:w), '&filetype') ==# 'coctree'
      return 1
    endif
  endfor
  return 0
endfunction

function! s:ToggleOutline() abort
  if s:HasCocTree()
    call CocAction('hideOutline')
  else
    call CocActionAsync('showOutline')
  endif
endfunction
nnoremap <silent> <leader>ot :call <SID>ToggleOutline()<CR>
