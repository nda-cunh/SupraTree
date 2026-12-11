vim9script

import autoload './DirectoryNode.vim' as ADirectoryNode
import autoload './FileNode.vim' as AFileNode
import autoload './Input.vim' as Popup
import autoload './InputBase.vim' as AInputBase
import autoload './Modified.vim' as AModified
import autoload './Node.vim' as ANode
import autoload './NodeType.vim' as NodeType
import autoload './PopupSave.vim' as PopupSave
import autoload './SpecialNode.vim' as ASpecialNode
import autoload './SpecialNodePrev.vim' as ASpecialNodePrev
import autoload './SpecialNodeCD.vim' as ASpecialNodeCD
import autoload './Toggle.vim' as Toggle
import autoload './Utils.vim' as Utils


type Input = AInputBase.IInput
type Node = ANode.Node
type SpecialNode = ASpecialNode.SpecialNode
type SpecialNodePrev = ASpecialNodePrev.SpecialNodePrev
type SpecialNodeCD = ASpecialNodeCD.SpecialNodeCD
type DirectoryNode = ADirectoryNode.DirectoryNode
type FileNode = AFileNode.FileNode
type Modified = AModified.Modified

const has_git: bool = executable('git') == 1
const has_svn: bool = executable('svn') == 1

# Each action maps to the normal-mode command it triggers. Users rebind the
# keys through g:supratree_mappings; a value can be a single key or a list of
# keys, so several keys can drive the same action (e.g. 's' and '<c-h>').
const MAP_ACTIONS = {
	open_edit:      'b:supra_tree.OnClick(Toggle.Enter)',
	open_tab:       'b:supra_tree.OnClick(Toggle.NewTab)',
	open_split:     'b:supra_tree.OnClick(Toggle.Split)',
	open_vsplit:    'b:supra_tree.OnClick(Toggle.VSplit)',
	close_all:      'b:supra_tree.CloseAllDirs()',
	back:           'b:supra_tree.OnBack()',
	jump_parent:    'b:supra_tree.JumpToParent()',
	next_sibling:   'b:supra_tree.JumpToSibling(1)',
	prev_sibling:   'b:supra_tree.JumpToSibling(-1)',
	rename:         'b:supra_tree.OnRename()',
	new_file:       'b:supra_tree.OnNewFile(false)',
	new_file_above: 'b:supra_tree.OnNewFile(true)',
	remove:         'b:supra_tree.OnRemove(false)',
	yank:           'b:supra_tree.OnYank(false)',
	paste:          'b:supra_tree.OnPaste()',
	save:           'b:supra_tree.SaveActions()',
	refresh:        'b:supra_tree.RefreshFileSystem()',
}

const DEFAULT_MAPPINGS = {
	open_edit:      ['<cr>'],
	open_tab:       ['t', '<c-t>'],
	open_split:     ['s', '<c-h>'],
	open_vsplit:    ['v', '<c-v>'],
	close_all:      ['W'],
	back:           ['-', '<bs>'],
	jump_parent:    ['P'],
	next_sibling:   ['>', '}'],
	prev_sibling:   ['<', '{'],
	rename:         ['i'],
	new_file:       ['o'],
	new_file_above: ['O'],
	remove:         ['dd'],
	yank:           ['yy'],
	paste:          ['p'],
	save:           ['<c-s>'],
	refresh:        ['r'],
}

# Apply the buffer-local key mappings for the current SupraTree buffer,
# honouring any user overrides in g:supratree_mappings. An empty key or list
# disables the action.
def ApplyMappings()
	const user: dict<any> = get(g:, 'supratree_mappings', {})
	for [action, cmd] in items(MAP_ACTIONS)
		var keys: any = get(user, action, DEFAULT_MAPPINGS[action])
		if type(keys) == v:t_string
			keys = [keys]
		endif
		for key in keys
			if key == ''
				continue
			endif
			execute printf('nnoremap <buffer> %s <scriptcmd>%s<cr>', key, cmd)
		endfor
	endfor
enddef

export def SetupTreeWindow()
	b:supra_tree.SetupWindow(win_getid())
enddef

export def SaveTreeActions()
	b:supra_tree.SaveActions()
enddef

export def QuitTree()
	SupraTreeBuffer.Quit()
enddef

export class SupraTreeBuffer
	public var general_node: DirectoryNode
	var buf: number # Buffer number
	var open_folders = [] # Contains the list of open folders
	var lnum: number # Current line number to write
	var table_actions: list<Node>
	var clipboard: list<Node> = []
	var hashtable: dict<Node> = {}
	# A redraw builds every line in memory first, then writes the buffer once:
	# a setbufline() per node is what dominates the cost otherwise.
	var pending_lines: list<string> = []
	var pending_props: list<dict<any>> = []

	def new(target_file: string)
		const buf = bufadd('SupraTree')
		execute 'buffer ' .. buf
		g:supra_tree = this
		b:supra_tree = this

		this.buf = buf

		this.Init_buffer()
		this.SetupWindow(win_getid())

		# --- Configurable key mappings (override via g:supratree_mappings) ---
		ApplyMappings()

		# --- Rapid Jumps (First/Last Sibling) ---
		nmap <buffer> J                 Pj<
		nmap <buffer> K                 Pj

		# --- Visual-mode operations (enter visual with V) ---
		vnoremap <buffer> d             <esc><scriptcmd>b:supra_tree.OnRemove(true)<cr>
		vnoremap <buffer> y             <esc><scriptcmd>b:supra_tree.OnYank(true)<cr>

		# --- Mouse Support ---
		nnoremap <buffer> <2-LeftMouse>  <scriptcmd>b:supra_tree.OnClick(Toggle.Enter)<cr>
		nnoremap <buffer> <3-LeftMouse>  <scriptcmd>b:supra_tree.OnClick(Toggle.Enter)<cr>
		nnoremap <buffer> <4-LeftMouse>  <scriptcmd>b:supra_tree.OnClick(Toggle.Enter)<cr>
		nnoremap <buffer> <c-]>          <scriptcmd>b:supra_tree.OnRightClick()<cr>
		nnoremap <buffer> <2-RightMouse> <scriptcmd>b:supra_tree.OnRightClick(true)<cr>
		nnoremap <buffer> <3-RightMouse> <scriptcmd>b:supra_tree.OnRightClick(true)<cr>

		augroup SupraTreeBuffer
			autocmd!
			execute 'autocmd BufWinEnter <buffer=' .. buf .. '> call SupraTree#SupraTreeBuffer#SetupTreeWindow()'
			execute 'autocmd BufWriteCmd <buffer=' .. buf .. '> call SupraTree#SupraTreeBuffer#SaveTreeActions()'
			execute 'autocmd BufWipeout <buffer=' .. buf .. '> call SupraTree#SupraTreeBuffer#QuitTree()'
		augroup END

		this.general_node = DirectoryNode.new(getcwd(), '', NodeType.SimpleFile, -1)
		this.general_node.Open()

		SupraTreeBuffer.JumpToNode(target_file)
	enddef

	def Init_buffer()
		const buf = this.buf
		echom "Init buffer " .. buf
		setbufvar(buf, '&buflisted', 0)
		setbufvar(buf, '&buftype', 'acwrite')
		setbufvar(buf, '&bufhidden', 'hide')
		setbufvar(buf, '&modeline', 0)
		setbufvar(buf, '&swapfile', 0)
		setbufvar(buf, '&undolevels', -1)
		setbufvar(buf, "&updatetime", 2500)
		setbufvar(buf, '&ea', 0)
		setbufvar(buf, '&winminwidth', 10)
		setbufvar(buf, '&filetype', 'SupraTree')
	enddef

	def SetupWindow(win: number)
		if win == -1
			return
		endif
		setwinvar(win, '&number', 0)
		setwinvar(win, '&relativenumber', 0)
		setwinvar(win, '&signcolumn', 'yes')
		setwinvar(win, '&fillchars', 'vert:│,eob: ')
		setwinvar(win, '&wrap', 0)
		setwinvar(win, '&winfixwidth', 1)
		setwinvar(win, '&cursorline', 1)
		setwinvar(win, '&wincolor', 'TreeNormalDark')
		setwinvar(win, '&winfixbuf', 1)
	enddef

	static def JumpToNode(file: string)
		if !exists('g:supra_tree')
			return
		endif

		const instance: SupraTreeBuffer = g:supra_tree
		const general_node: DirectoryNode = instance.general_node
		var full_target = fnamemodify(file, ':p')
		var root_path = general_node.GetFullPath()

		if stridx(full_target, root_path) != 0
			return
		endif

		general_node.OpenPath(full_target)
		instance.Refresh()
		instance.GoToPath(full_target)
	enddef

	def GetBuf(): number
		return this.buf
	enddef

	static def Quit()
		silent! unlet g:supratree_isopen
		silent! unlet t:supratree_isopen
		silent! unlet g:supra_tree
		silent! unlet b:supra_tree
	enddef

	def GoToPath(path: string)
		const total_nodes = len(this.table_actions)
		var lnum = 0

		while lnum < total_nodes
			const node = this.table_actions[lnum]
			if node.GetFullPath() == path
				var winid = bufwinid(this.buf)
				if winid != -1
					win_execute(winid, $'cursor({lnum + 1}, 1)')
					win_execute(winid, 'normal! zz')
				endif
				return
			endif
			lnum += 1
		endwhile
	enddef

	def RefreshFileSystem()
		var modified = Modified.new()
		this.general_node.GetAllSaveActions(modified)
		if modified.IsEmpty() == true
			this.RefreshWithOpenedDirs(modified.GetOpenedDirectories())
		endif
	enddef

	def RefreshWithOpenedDirs(opened_dirs: list<string>)
		t:OpenedDirs = opened_dirs
		var path = this.general_node.GetFullPath()
		this.general_node = DirectoryNode.new(path, '', NodeType.SimpleFile, -1)
		this.general_node.Open()
		unlet t:OpenedDirs
		this.RefreshKeepPos()
	enddef

	def RefreshKeepPos()
		const winnid = bufwinid(this.buf)
		if winnid != -1
			win_execute(winnid, 'b:saveview = winsaveview()')
		endif
		this.Refresh()
		if winnid != -1
			win_execute(winnid, 'call winrestview(b:saveview)')
		endif
		unlet! b:saveview
	enddef

	def RefreshPalette()
		var winnid = bufwinid(this.buf)
		if winnid == -1
			return
		endif
		if exists('g:supratree_icons_glyph_palette_func')
			win_execute(winnid, "silent! call(g:supratree_icons_glyph_palette_func, [])")
		endif
	enddef

	def Refresh()
		setbufvar(this.buf, '&modifiable', 1)
		this.DrawHeader(this.general_node.GetFullPath())
		this.general_node.DrawChilds()
		# The buffer is only cleared here, so it never sits empty while drawing.
		this.FlushLines()

		this.RefreshPalette()

		setbufvar(this.buf, '&modified', 0)
		setbufvar(this.buf, '&modifiable', 0)

		this.hashtable = {}
		#### Git support add sign to the lines
		for nb in range(1, len(this.table_actions))
			const node = this.table_actions[nb - 1]
			const full_path = node.GetFullPath()
			if full_path == '' || full_path == '/'
				continue
			endif
			this.hashtable[full_path] = node
		endfor
		this.GitRefresh()
		this.SvnRefresh()
	enddef

	def SvnRefresh()
		if this.hashtable == {} || !has_svn
			return
		endif

		sign_unplace('SupraTreeGitGroup', {buffer: this.buf})

		const root = this.general_node.GetFullPath()

		job_start(['svn', 'status'], {
			out_cb: (channel, msg) => {
				if len(msg) < 4 | return | endif
				var status = msg[0]
				var path_part = msg[8 :]

				const full_path = root .. path_part

				if has_key(this.hashtable, full_path)
					const node = this.hashtable[full_path]
					this.ApplySignToNode(node, status, 1)
				endif
			}})
	enddef


	def GitRefresh()
		if this.hashtable == {} || !has_git
			return
		endif

		sign_unplace('SupraTreeGitGroup', {buffer: this.buf})

		const root = this.general_node.GetFullPath()

		job_start(['git', 'status', '--porcelain'], {
			out_cb: (channel, msg) => {
				if len(msg) < 4 | return | endif

				var status = msg[: 1]
				var path_part = msg[3 :]

				if status =~ 'R' || status =~ 'C'
					path_part = split(path_part, ' -> ')[1]
				endif

				const full_path = root .. path_part

				if has_key(this.hashtable, full_path)
					const node = this.hashtable[full_path]
					this.ApplySignToNode(node, status, 0)
				endif
			}})
	enddef

	# 0 = git, 1 = svn
	def ApplySignToNode(node: Node, status: string, mode: number)
		var sign_name: string
		if mode == 0
			if status == ' M'
				sign_name = 'SupraTreeGitModified'
			elseif status == 'A ' || status == '??'
				sign_name = 'SupraTreeGitAdded'
			elseif status == 'D '
				sign_name = 'SupraTreeGitDeleted'
			elseif status == 'R '
				sign_name = 'SupraTreeGitRenamed'
			elseif status == 'C '
				sign_name = 'SupraTreeGitCopied'
			else
				return
			endif
		elseif mode == 1
			if status == 'M'
				sign_name = 'SupraTreeGitModified'
			elseif status == 'A' || status == '?'
				sign_name = 'SupraTreeGitAdded'
			elseif status == 'D'
				sign_name = 'SupraTreeGitDeleted'
			else
				return
			endif
		endif

		const lnum = node.GetLineNumber()
		const sn = sign_getplaced(this.buf, {lnum: lnum, group: '*'})
		if empty(sn[0].signs) == 1
			sign_place(0, 'SupraTreeGitGroup', sign_name, this.buf, {lnum: lnum})
		endif
	enddef

	#######################################################
	# Save Actions  (called on BufWriteCmd) or with <C-S>
	#######################################################
	# Called from inside an input popup filter: the save popup can only be
	# opened once that popup is closed and its filter has returned.
	def DeferSaveActions()
		timer_start(0, (_) => this.SaveActions(true))
	enddef

	# skip_confirm applies a lone pending action straight away: the user just
	# typed it in, listing that single action back to them buys nothing.
	def SaveActions(skip_confirm: bool = false)
		try
		var modified = Modified.new()

		this.general_node.GetAllSaveActions(modified)

		if modified.IsEmpty() == true
			throw "SupraTree: No changes to save."
		endif

		if skip_confirm == true && modified.Count() == 1
			modified.ApplyAll()
			this.RefreshWithOpenedDirs(modified.GetOpenedDirectories())
			return
		endif

		var SavePopup = PopupSave.PopupSave.new(modified)

		SavePopup.OnYes(() => {
			modified.ApplyAll()
			this.RefreshWithOpenedDirs(modified.GetOpenedDirectories())
		})

		SavePopup.OnCancel(() => {
			this.RefreshWithOpenedDirs(modified.GetOpenedDirectories())
		})
		catch
			echohl ErrorMsg
			echo 'SupraTree Save Error: ' .. v:exception
			echohl None
		endtry
	enddef

	# search in dict if the path exist if exist general_node become the node
	# of the path else create a new node with the path and set it as
	# general_node
	def ChangeRoot(new_path: string)
		if has_key(this.hashtable, new_path)
			# check if the node is a directory if not create a new node with the path
			const node = this.hashtable[new_path]
			if node->instanceof(DirectoryNode) == true
				this.general_node = <DirectoryNode>node
				this.general_node.UpdateDepth(-1)
			else
				# get the parent of the node
				const parent = node.GetParent()
				this.general_node = <DirectoryNode>parent
				this.general_node.UpdateDepth(-1)
			endif
		endif
		this.RefreshFileSystem()
	enddef

	def CloseAllDirs()
		this.general_node.Close()
		this.general_node.Open()
	enddef

	def JumpToParent()
		const winnid = bufwinid(this.buf)
		if winnid == -1
			return
		endif
		const current_lnum = line('.', winnid)
		const current_node = this.table_actions[current_lnum - 1]
		const parent_node = current_node.GetParent()

		if parent_node.GetFullPath() == this.general_node.GetFullPath()
			search('\.\.\/')
		else
			cursor(parent_node.GetLineNumber(), 1)
			normal! zz
		endif
	enddef

	def JumpToSibling(direction: number)
		const total_lines = len(this.table_actions)
		if total_lines <= 1
			return
		endif

		var current_lnum = line('.')
		var current_node = this.table_actions[current_lnum - 1]
		var target_depth = current_node.depth

		var search_lnum = current_lnum + direction
		var attempts = 0

		while attempts < total_lines
			if search_lnum > total_lines
				search_lnum = 1
			elseif search_lnum < 1
				search_lnum = total_lines
			endif

			var next_node = this.table_actions[search_lnum - 1]

			if next_node->instanceof(SpecialNode)
				search_lnum += direction
				attempts += 1
				continue
			endif

			if next_node.depth == target_depth
				cursor(search_lnum, 0)
				normal! zz 
				return
			endif

			search_lnum += direction
			attempts += 1
		endwhile
	enddef
	# draw the tree header
	def DrawHeader(pwd: string)
		const path = fnamemodify(pwd, ':~')
		this.lnum = 1
		this.table_actions = []
		this.pending_lines = []
		this.pending_props = []

		this.NewAddLine(path, SpecialNodeCD.new())
		this.NewAddLine('', SpecialNode.new('null'))
		this.NewAddLine(Utils.GetIcons('', 2) .. ' ../', SpecialNodePrev.new())
	enddef

	def NewAddLine(line: string, node: Node)
		add(this.pending_lines, line)
		add(this.table_actions, node)
		node.SetLineNumber(this.lnum)
		this.lnum += 1
	enddef

	# Write everything Draw() accumulated.
	def FlushLines()
		deletebufline(this.buf, 1, '$')
		setbufline(this.buf, 1, this.pending_lines)
		for p in this.pending_props
			prop_add(p.lnum, 1, {type: p.type, length: p.length, bufnr: this.buf})
		endfor
		this.pending_lines = []
		this.pending_props = []
	enddef

	######################################
	# Events 
	######################################

	def OnNewFile(is_up: bool)
		const current_lnum = line('.')
		const target_lnum = is_up ? current_lnum - 1 : current_lnum

		var node_parent: Node
		{
			var index = current_lnum + (is_up == true ? -1 : 0)
			var test_node: Node = this.table_actions[index - 1]
			if test_node->instanceof(DirectoryNode) == true
				node_parent = test_node
			elseif test_node->instanceof(FileNode) == true
				node_parent = test_node.GetParent()
			else
				node_parent = this.general_node
			endif
		}

		setbufvar(this.buf, '&modifiable', 1)

		append(target_lnum, "")

		cursor(target_lnum + 1, 1)

		var input = CreatePopup('', '󰑕 New File')

		input.AddCbChanged((key, line) => {
			setbufline(this.buf, target_lnum + 1, '  ' .. input.GetPrompt() .. line)
		})

		input.AddCbQuit(() => {
			this.RefreshKeepPos()
		})

		var Validate: func(string) = (new_name) => {
			if len(new_name) == 0
				throw "File name cannot be empty."
			endif

			var parts = split(new_name, '/')
			var is_dir = new_name[-1] == '/'

			for p in parts
				if p !~# '\v^[a-zA-Z0-9._ -]+$'
					throw "Invalid name segment: " .. p
				endif
			endfor

			var current_parent: Node
			if node_parent->instanceof(DirectoryNode) == true
				current_parent = node_parent
			else
				current_parent = node_parent.GetParent()
			endif


			var limit = len(parts) - 1
			for i in range(0, limit - 1)
				var dir_name = parts[i]
				var found = false

				if current_parent->instanceof(DirectoryNode)
					var dir_parent = <DirectoryNode>current_parent
					for child in dir_parent.children
						if child.name == dir_name && child->instanceof(DirectoryNode)
							current_parent = child
							found = true
							break
						endif
					endfor
				endif

				if !found
					var next_node = DirectoryNode.new(current_parent.GetFullPath(), dir_name, NodeType.NewFile, current_parent.depth + 1)
					current_parent.AddChild(next_node)
					current_parent = next_node
				endif
			endfor

			var final_name = parts[-1]
			var final_node: Node
			if is_dir
				final_node = DirectoryNode.new(current_parent.GetFullPath(), final_name, NodeType.NewFile, current_parent.depth + 1)
			else
				final_node = FileNode.new(current_parent.GetFullPath(), final_name, NodeType.NewFile, current_parent.depth + 1)
			endif

			current_parent.AddChild(final_node)


			this.Refresh()
			input.Close()
			this.GoToPath(final_node.GetFullPath())
		}

		input.AddCbEnter(Validate)
		input.AddCbKey("\<C-s>", (new_name) => {
			Validate(new_name)
			this.DeferSaveActions()
		})
	enddef

	def ChangeDirectory(new_path: string)
		const actual_path = this.general_node.GetFullPath()
		var target_path: string
		if new_path[0] == '/'
			target_path = simplify(new_path)
		else
			target_path = simplify(actual_path .. '/' .. new_path)
		endif

		if target_path == simplify(actual_path .. '/..')
			this.OnBack()
			return
		endif

		if !isdirectory(target_path)
			echohl ErrorMsg | echo "SupraTree: Invalid directory -> " .. target_path | echohl None
			return
		endif

		if has_key(this.hashtable, target_path)
			const node = this.hashtable[target_path]
			if node->instanceof(DirectoryNode)
				this.general_node = <DirectoryNode>node
			else
				this.general_node = <DirectoryNode>node.GetParent()
			endif
			this.general_node.UpdateDepth(-1)
		else
			this.general_node = DirectoryNode.new(target_path, '', NodeType.SimpleFile, -1)
			this.general_node.Open()
		endif

		this.RefreshFileSystem()
		cursor(3, 1) 
	enddef

	def OnRename()
		const current_lnum = line('.')
		const node = this.table_actions[current_lnum - 1]

		if node->instanceof(SpecialNode)
			throw "Cannot rename this item."
		endif
		if node.type == NodeType.Deleted
			throw "Cannot rename a deleted file."
		endif

		noautocmd setbufvar(this.buf, '&modifiable', 1)

		var input = CreatePopup(node.name, '󰒓 Rename File')

		input.AddCbChanged((key, line) => {
			setbufline(this.buf, current_lnum, node.GetPrefixLine() .. '│ ' .. input.GetPrompt() .. line)
		})

		input.AddCbQuit(() => {
			this.RefreshKeepPos()
			setbufvar(this.buf, '&modifiable', 0)
		})

		var Validate: func(string) = (new_name) => {
			node.Rename(new_name)
			this.Refresh()
			input.Close()
			this.GoToPath(node.GetFullPath())
			setbufvar(this.buf, '&modifiable', 0)
		}

		input.AddCbEnter(Validate)
		input.AddCbKey("\<C-s>", (new_name) => {
			Validate(new_name)
			this.DeferSaveActions()
		})
	enddef

	def OnYank(visual: bool)
		this.OnVisual(visual, (node) => {
			# do nothing for yank
		})
		echo 'Yanked ' .. len(this.clipboard) .. ' items to clipboard.'
	enddef

	def OnRemove(visual: bool)
		this.OnVisual(visual, (node) => {
			node.SetDeleted()
		})
		this.RefreshKeepPos()
	enddef

	def OnVisual(visual: bool, Func: func(Node): void)
		const lnum = line('.')
		const e = &filetype
		var min: number
		var max: number
		if visual
			min = getpos("'<")[1]
			max = getpos("'>")[1]
		else
			min = line('.')
			if exists('v:count') && v:count != 0
				max = min + v:count - 1
			else
				max = min
			endif
		endif

		if max > line('$')
			max = line('$')
		endif
		this.clipboard = []
		for nb in range(min, max)
			const node = this.table_actions[nb - 1]
			add(this.clipboard, node)
			Func(node)
		endfor
		# Add all path to the clipboard
		var clip_content = this.clipboard
			->mapnew((_, node) => node.GetFullPath())
			->join("\n")
		setreg('"', clip_content)
		if has('clipboard')
			setreg('+', clip_content)
		endif
	enddef

	def OnPaste()
		try
		if len(this.clipboard) == 0
			throw "Clipboard is empty."
		endif

		const current_lnum = line('.')
		var test_node: Node = this.table_actions[current_lnum - 1]
		var node_parent: Node
		if test_node->instanceof(DirectoryNode) == true
			node_parent = test_node
		else
			node_parent = test_node.GetParent()
		endif
		if node_parent->instanceof(SpecialNode)
			throw "Cannot paste here."
		endif

		for node in this.clipboard
			var new_node: Node
			var try_i = 0
			while try_i != 200
				try
					var ext = fnamemodify(node.name, ':e')
					var new_name: string
					if try_i != 0
						new_name = fnamemodify(node.name, ':r') .. '_copy' .. try_i
						if ext != ''
							new_name ..= '.' .. ext
						endif
					else
						new_name = node.name
					endif

					var new_dest = node_parent.GetFullPath()

					if node->instanceof(DirectoryNode) == true
						new_node = DirectoryNode.new(new_dest, new_name, NodeType.Copy, node_parent.depth + 1)
					else
						new_node = FileNode.new(new_dest, new_name, NodeType.Copy, node_parent.depth + 1)
					endif
					node_parent.AddChild(new_node)
					new_node.MarkAsCopied(node.GetFullPath())
				catch
					try_i += 1
					continue
				endtry
				break
			endwhile
		endfor

		this.RefreshKeepPos()
		echo 'Pasted ' .. len(this.clipboard) .. ' items from clipboard.'
		catch
			echohl ErrorMsg
			echo 'SupraTree Paste Error: ' .. v:exception
			echohl None
		endtry
	enddef

	def OnClick(type: Toggle.Type)
		try
			const node = this.table_actions[line('.') - 1]
			node.Action(type)
		catch
			echohl ErrorMsg
			echo 'SupraTree Action Error: ' .. v:exception
			echohl None
		endtry
	enddef

	def OnBack()
		var special = SpecialNodePrev.new()
		special.Action(Toggle.Enter)
	enddef

	def OnRightClick(mouse: bool = false)
		if mouse
			var pos = getmousepos()

			# Move the cursor to the click location
			win_execute(pos.winid, $'cursor({pos.line}, {pos.column})')
		endif
		const node = this.table_actions[line('.') - 1]
		this.ChangeRoot(node.GetFullPath())
	enddef
endclass


##########################################
# Utility Functions
##########################################

def CreatePopup(initial_text: string, title: string): Input
	const icon = Utils.GetIcons(initial_text)
	var input = Popup.Create(icon .. ' ', {
		minwidth: 24,
		title: title,
		line: "cursor-3",
		col: "cursor+1",
		moved: [0, 2000]
	})
	input.SetInput(initial_text)
	input.AddCbChanged((key, line) => {
		const ic = Utils.GetIcons(line) # preload icon cache
		input.SetPrompt(ic .. ' ')
	})
	win_execute(input.GetWid(), 'silent! call(g:supratree_icons_glyph_palette_func, [])')
	return input
enddef
