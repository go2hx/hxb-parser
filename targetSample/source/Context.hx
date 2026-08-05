import haxe.io.Path;
import hxb.HxbArchive;
import hxb.HxbClassField;
import hxb.HxbModule;
import hxb.HxbModuleType;
import hxb.HxbModuleType.HxbClass;
import hxb.HxbType;
import hxb.Typed.HxbTypedExpr;
import hxb.print.TypedExprPrinter;
import sys.FileSystem;
import sys.io.File;

using StringTools;

class Context {
	static inline var TARGET = "haxe2";

	static inline var ENTRY = "Entry";

	final archive:HxbArchive;
	final outputDirectory:String;
	final stdDirectory:String;
	final printer = new TypedExprPrinter();

	public function new(archive:HxbArchive, outputDirectory:String, stdDirectory:String) {
		this.archive = archive;
		this.outputDirectory = outputDirectory;
		this.stdDirectory = Path.removeTrailingSlashes(Path.normalize(stdDirectory));
	}

	public function build(mainClassName:String):Void {
		var main:Null<String> = null;

		for (ref in archive.modulesOf(TARGET)) {
			final module = archive.decode(ref);
			if (isStd(module))
				continue;

			final source = new StringBuf();
			if (module.pack.length > 0)
				source.add("package " + module.pack.join(".") + ";\n\n");

			for (type in module.types) {
				switch (type) {
					case MClass(c):
						source.add(classDecl(c) + "\n\n");
						if (hasMain(c) && (main == null || module.dotPath() == mainClassName))
							main = reference(module, c.path.name);
					case _:
				}
			}

			write(module.pack, module.name + ".hx", source.toString());
		}

		writeEntry(main);
	}

	function isStd(module:HxbModule):Bool {
		return module.file != null && Path.normalize(module.file).startsWith(stdDirectory + "/");
	}

	static function reference(module:HxbModule, name:String):String {
		return name == module.name ? module.dotPath() : module.dotPath() + "." + name;
	}

	static function hasMain(c:HxbClass):Bool {
		for (cf in c.statics)
			if (cf.name == "main")
				return true;
		return false;
	}

	function classDecl(c:HxbClass):String {
		final buf = new StringBuf();
		buf.add("class " + c.path.name + " {\n");
		if (c.constructor != null)
			buf.add(field(c.constructor, false, "new"));
		for (cf in c.fields)
			buf.add(field(cf, false));
		for (cf in c.statics)
			buf.add(field(cf, true));
		buf.add("}");
		return buf.toString();
	}

	function field(cf:HxbClassField, isStatic:Bool, ?name:String):String {
		if (name == null)
			name = TypedExprPrinter.ident(cf.name);

		final modifiers = "\tpublic " + (isStatic ? "static " : "");

		return switch (cf.kind) {
			case KVar(_, _):
				modifiers + "var " + name + ":" + printer.typeOr(cf.type, "Dynamic")
				+ (cf.expr == null ? "" : " = " + printer.expr(cf.expr.expr)) + ";\n";
			case KMethod(_):
				modifiers + "function " + name + method(cf) + "\n";
		}
	}

	function method(cf:HxbClassField):String {
		final signature = switch (cf.type) {
			case TFun(args, ret): {args: args, ret: ret};
			case _: {args: [], ret: (TVoid : HxbType)};
		}
		final fn = cf.expr == null ? null : switch (cf.expr.expr.expr) {
			case TFunction(fn): fn;
			case _: null;
		}

		var out = "(" + [for (i in 0...signature.args.length) printer.argDecl(fn == null ? null : fn.args[i], signature.args[i], i)].join(", ") + ")";

		// A constructor may not declare a return type.
		if (cf.name != "new") {
			final ret = printer.type(signature.ret);
			if (!printer.approximated)
				out += ":" + ret;
		}

		if (fn == null)
			return out + " throw \"no body was serialized for this field\";";
		return out + " " + body(fn.expr, signature.ret);
	}

	function body(e:HxbTypedExpr, ret:HxbType):String {
		printer.indent = 2;
		return "{\n\t\t@:privateAccess " + printer.body(e) + ";"
			+ (ret == TVoid ? "" : "\n\t\tthrow \"unreachable\";") + "\n\t}";
	}

	function write(pack:Array<String>, name:String, content:String):Void {
		final dir = Path.join([outputDirectory].concat(pack));
		ensureDirectory(dir);
		File.saveContent(Path.join([dir, name]), content);
	}

	function writeEntry(main:Null<String>):Void {
		ensureDirectory(outputDirectory);

		final hxml = ["--class-path " + FileSystem.absolutePath(outputDirectory)];
		if (main != null) {
			write([], ENTRY + ".hx", 'class $ENTRY {\n\tpublic static function main():Void {\n\t\t@:privateAccess $main.main();\n\t}\n}\n');
			hxml.push("--run " + ENTRY);
		}
		File.saveContent(Path.join([outputDirectory, "build.hxml"]), hxml.join("\n") + "\n");
	}

	function ensureDirectory(dir:String):Void {
		if (!FileSystem.exists(dir)) {
			ensureDirectory(Path.directory(dir));
			FileSystem.createDirectory(dir);
		}
	}
}
