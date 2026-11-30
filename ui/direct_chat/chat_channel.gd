class_name ChatChannel
extends RefCounted
## The chat's channels. Apart from DirectChat, the chat window: ChatNetwork, an autoload, names them, and an
## autoload that names the window compiles and loads most of the game at boot, before its first frame
## (2026-11-19).

enum ChannelE {
	GENERAL,
	DIRECT_MESSAGE,
	GROUP,
	CORPORATION,
	REGION,
	UNSPECIFIED,
	## Local chat: shown as a bubble over the speaker, heard by the players near them (GORC).
	SAY
}

## The channels a player writes to, in the order the chat shows them: its tabs and its channel menu both
## list these, so the two never disagree (playtest 2026-11-29: Squad had a tab and no menu entry, Region a
## menu entry and no tab). REGION is not here: the chat broker has no region topic (chatauth). A private
## thread has its own pinned bar.
const POSTABLE: Array[int] = [ChannelE.GENERAL, ChannelE.SAY, ChannelE.GROUP, ChannelE.CORPORATION]
