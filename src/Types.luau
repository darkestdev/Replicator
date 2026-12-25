--!strict

local Trove = require(script.Parent.Parent.Trove) :: any
local Signal = require(script.Parent.Parent.Signal) :: any

type Signal = typeof(Signal.new())
type Cleaner = typeof(Trove.new())

export type ValidPath = { string | number } | string | number
export type ToOptions = { Player } | Player | "All"

export type Hook = (
	self: Replica,
	Path: ValidPath,
	Callback: (...any) -> nil,
	SuppressOld: boolean?
) -> { Disconnect: () -> nil }

export type Replica = {
	Id: string,
	Name: string,
	Tags: { any }?,
	__Number: number,
	__IsParent: boolean?,

	WriteLib: ModuleScript?,
	__WriteLib: { [any]: any }?,

	__Fired: Signal,
	__Write: Signal,
	__Change: Signal,
	__Cleaner: Cleaner,
	Destroying: Signal,

	ListenToWrite: Hook?,
	ListenToChange: Hook?,
	ListenToNewKey: Hook?,
	AddCleanupMethod: (self: Replica, Method: any, CleanupMethod: any?) -> any,
	ListenToKeyRemoved: Hook?,
}

export type ReplicaTable = {
	Get: (self: ReplicaTable) -> any,
	Insert: (self: ReplicaTable, Key: (string | number)?, Value: any) -> nil,
	Remove: (self: ReplicaTable, Key: string | number) -> nil,
}

export type ServerReplica = Replica & {
	Data: ReplicaTable,
	__Parent: ServerReplica?,

	To: ToOptions?,
	Parent: ServerReplica?,

	Write: (self: ServerReplica, Method: string, ...any) -> ...any,
	Destroy: (self: ServerReplica) -> nil,
	SetValue: (self: ServerReplica, Path: ValidPath, Value: any) -> nil,
	SetParent: (self: ServerReplica, Parent: ServerReplica?) -> nil,
	DestroyFor: (self: ServerReplica, Player: Player) -> nil,
	ReplicateFor: (self: ServerReplica, Player: Player) -> nil,
}

export type ClientReplica = Replica & {
	Data: { [string | number]: any }?,
	Parent: ClientReplica?,
	Destroy: (self: ClientReplica) -> nil,
}

export type Config = {
	Name: string,
	Tags: { any }?,
	Data: { [string | number]: any }?,
	WriteLib: ModuleScript?,
	IsParent: boolean?,
}

export type ServerConfig = Config & {
	To: ToOptions,
	Parent: ServerReplica?,
}

export type ServerReplicator = {
	NewReplica: (Config: Config) -> ServerReplica?,
}

export type ClientReplicator = {
	ListenToNewReplica: (Name: string, Callback: (Replica: ClientReplica) -> nil) -> () -> (),
}

return {}
