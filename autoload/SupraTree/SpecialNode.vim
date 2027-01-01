vim9script

import autoload './Node.vim' as Node
import autoload './Toggle.vim' as Toggle

export class SpecialNode extends Node.Node
	var action: string

	def new(this.action)
	enddef

	def GetKlassType(): string
		return 'Special'
	enddef

	# Header entries create items at the current tree root.
	def CreateChild(path: string): Node.Node
		const singleton: any = g:supra_tree
		return singleton.general_node.CreateChild(path)
	enddef

	def Draw(is_end: bool = false)
	enddef

	def Action(type: Toggle.Type)
		echom "SpecialNode Action: " .. this.action
	enddef
endclass

