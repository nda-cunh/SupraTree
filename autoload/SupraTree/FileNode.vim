vim9script

import autoload './Node.vim' as Node
import autoload './NodeType.vim' as NodeType
import autoload './Toggle.vim' as Toggle
import autoload './Utils.vim' as Utils 

export class FileNode extends Node.Node
	def new(this.parent, this.name, this.type, this.depth)
	enddef

	def GetKlassType(): string
		return 'File'
	enddef

	# Files cannot contain children; creation is performed by their directory.
	def CreateChild(path: string): Node.Node
		const parent: any = this.node_parent
		return parent.CreateChild(path)
	enddef

	def Draw(is_end: bool = false)
		const singleton: any = g:supra_tree 
		const prefix = Utils.GetPrefixLine(this.depth)
		const full_path = this.parent .. '/' .. this.name
		var icon: string
		if this.type == NodeType.Deleted
			icon = Utils.GetIcons('', 3)
		else
			icon = Utils.GetIcons(full_path)
		endif

		if this.depth == 0
			singleton.NewAddLine(prefix .. '  ' .. icon .. ' ' .. this.GetSuffix(), this)
		else
			const line = '' .. prefix .. (this.is_last ? '╰ ' : '│ ') .. icon .. ' ' .. this.GetSuffix()
			singleton.NewAddLine(line, this)
		endif

		super.AddPropAttribute()
	enddef

	def Action(type: Toggle.Type)
		# Only support open the file when it's a simple file, otherwise throw
		if this.type != NodeType.Deleted && this.type != NodeType.SimpleFile
			if this.type == NodeType.NewFile
				throw "Save the new file before opening."
			elseif this.type == NodeType.Renamed
				throw "Save the renamed file before opening."
			elseif this.type == NodeType.Copy
				throw "Save the copied file before opening."
			else
				throw "Type " .. this.type .. " not supported to open."
			endif
		endif

		wincmd p
		const buf = bufnr('%')
		const full_path = fnameescape(this.GetFullPath())
		if type == Toggle.Enter
			if getbufvar(buf, '&modified') == true
				execute 'split ' .. full_path
			else
				execute 'edit ' .. full_path
			endif
		elseif type == Toggle.Split
			execute 'split ' .. full_path
		elseif type == Toggle.VSplit
			execute 'vsplit ' .. full_path
		elseif type == Toggle.NewTab
			execute 'tabnew ' .. full_path
		endif
	enddef
endclass
