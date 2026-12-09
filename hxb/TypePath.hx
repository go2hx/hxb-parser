package hxb;

/**
	The fully-qualified path of a module type: its package, the *module* it lives
	in, and the type's own name (which differs from the module name for secondary
	types declared in the same file).

	HXB stores cross-references as these paths (the compiler's `full_path`), so
	`hxb` exposes them directly instead of opaque indices.
**/
@:structInit
class TypePath {
	public var pack:Array<String>;
	public var moduleName:String;
	public var name:String;

	var cachedModuleDotPath:Null<String> = null;
	var cachedDotPath:Null<String> = null;

	public function new(pack:Array<String>, moduleName:String, name:String) {
		this.pack = pack;
		this.moduleName = moduleName;
		this.name = name;
	}

	/** The dotted module path, e.g. `haxe.ds.Vector`. **/
	public function moduleDotPath():String {
		if (cachedModuleDotPath == null)
			cachedModuleDotPath = pack.length == 0 ? moduleName : pack.join(".") + "." + moduleName;
		return cachedModuleDotPath;
	}

	/** The dotted type path. Equals the module path unless this is a sub-type. **/
	public function dotPath():String {
		if (cachedDotPath == null) {
			final m = moduleDotPath();
			cachedDotPath = name == moduleName ? m : m + "." + name;
		}
		return cachedDotPath;
	}

	public function toString():String {
		return dotPath();
	}
}
