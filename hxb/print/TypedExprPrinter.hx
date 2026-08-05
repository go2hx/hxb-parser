package hxb.print;

import hxb.Typed;
import hxb.Ast.HxbBinop;
import hxb.Ast.HxbUnop;
import hxb.HxbClassField.HxbTypeParam;
import hxb.HxbType.HxbAnon;
import hxb.HxbType.HxbFunArg;

using StringTools;

/**
	Renders a `hxb.Typed.HxbTypedExpr` back to Haxe source.

	The output is meant to compile: type references are fully qualified, and the
	forms the typer lowers pattern matching into (`TEnumIndex`, `TEnumParameter`)
	are rendered through `Type`, which has no dedicated syntax but the same
	runtime meaning. What cannot be spelled in Haxe at all — monomorphs, the
	static type of an abstract, `@:const` type parameters — degrades to `Dynamic`
	and raises `approximated`, so callers can drop an optional type hint rather
	than emit a wrong one.

	Type parameters are referenced by scope and index in HXB, so `typeParams` and
	`fieldParams` must be set to the enclosing declaration's parameter names
	before printing anything that mentions them:

	```haxe
	final p = new TypedExprPrinter();
	p.typeParams = [for (tp in cls.params) tp.name];
	p.fieldParams = [for (tp in field.params) tp.name];
	Sys.println(p.expr(field.expr.expr));
	```
**/
class TypedExprPrinter {
	static final KEYWORDS = [
		"abstract", "break", "case", "cast", "catch", "class", "continue", "default", "do", "dynamic", "else", "enum", "extends", "extern", "false",
		"final", "for", "function", "if", "implements", "import", "in", "inline", "interface", "macro", "new", "null", "operator", "overload",
		"override", "package", "private", "public", "return", "static", "super", "switch", "this", "throw", "true", "try", "typedef", "untyped",
		"using", "var", "while"
	];

	/** Names of the enclosing type's type parameters, for `TPSType` references. **/
	public var typeParams:Array<String> = [];

	/** Names of the enclosing field's type parameters, for `TPSField` references. **/
	public var fieldParams:Array<String> = [];

	/** Set by `type()` when part of the rendered type had to fall back to `Dynamic`. **/
	public var approximated(default, null):Bool = false;

	/** Indentation the next printed block starts at, in tabs. **/
	public var indent:Int = 0;

	var tmpCount:Int = 0;
	var anonStack:Array<HxbAnon> = [];

	public function new() {}

	/** Print a typed expression with no enclosing type-parameter scope. **/
	public static function print(e:HxbTypedExpr):String {
		return new TypedExprPrinter().expr(e);
	}

	function pad():String {
		return "".rpad("\t", indent);
	}

	// ------------------------------------------------------------ expressions

	/** Print one typed expression. **/
	public function expr(e:HxbTypedExpr):String {
		return switch (e.expr) {
			case TConst(c): constant(c);
			case TLocal(v): varName(v);
			case TIdent(s): "untyped " + s;
			case TArray(e1, e2): target(e1) + "[" + expr(e2) + "]";
			case TBinop(op, e1, e2): "(" + expr(e1) + " " + binop(op) + " " + expr(e2) + ")";
			case TField(e1, fa): target(e1) + "." + fieldName(fa);
			case TTypeExpr(m): moduleType(m);
			case TParenthesis(e1): "(" + expr(e1) + ")";
			case TObjectDecl(fields): objectDecl(fields);
			case TArrayDecl(el): "[" + [for (x in el) expr(x)].join(", ") + "]";
			case TCall(e1, el): target(e1) + "(" + [for (x in el) expr(x)].join(", ") + ")";
			case TNew(c, params, el): "new " + typePath(c) + knownTypeArgs(params) + "(" + [for (x in el) expr(x)].join(", ") + ")";
			case TUnop(op, postFix, e1): postFix ? "(" + expr(e1) + unop(op) + ")" : "(" + unop(op) + expr(e1) + ")";
			case TFunction(tf): "(" + func(tf) + ")";
			case TVar(v, ev): varDecl(v, ev);
			case TBlock(el): block(el);
			case TIf(econd, eif, eelse):
				"(if (" + expr(econd) + ") " + expr(eif) + (eelse == null ? "" : " else " + expr(eelse)) + ")";
			case TWhile(econd, e1, true): "while (" + expr(econd) + ") " + expr(e1);
			case TWhile(econd, e1, false): "do " + expr(e1) + " while (" + expr(econd) + ")";
			case TSwitch(subject, cases, edef): switchExpr(subject, cases, edef);
			case TTry(e1, catches): tryExpr(e1, catches);
			case TReturn(null): "return";
			case TReturn(e1): "return " + expr(e1);
			case TBreak: "break";
			case TContinue: "continue";
			case TThrow(e1): "throw " + expr(e1);
			case TCast(e1, m): castExpr(e1, m);
			// Metadata is either compiler-internal or already reflected in the typed
			// tree, so it is dropped rather than replayed onto untyped syntax.
			case TMeta(_, e1): expr(e1);
			case TEnumParameter(e1, _, index): "(cast Type.enumParameters(" + expr(e1) + ")[" + index + "])";
			case TEnumIndex(e1): "Type.enumIndex(" + expr(e1) + ")";
		}
	}

	/** Print a block, wrapping `e` in one if it is not a block already. **/
	public function body(e:HxbTypedExpr):String {
		return switch (e.expr) {
			case TBlock(el): block(el);
			case _: block([e]);
		}
	}

	/** Print `{ … }` around a statement list. **/
	public function block(el:Array<HxbTypedExpr>):String {
		if (el.length == 0)
			return "{}";
		indent++;
		final lines = [for (x in el) pad() + expr(x) + ";"];
		indent--;
		return "{\n" + lines.join("\n") + "\n" + pad() + "}";
	}

	/** Print a function literal, `function(…):Ret { … }`. **/
	public function func(tf:HxbTFunc):String {
		final args = [for (i in 0...tf.args.length) argDecl(tf.args[i], null, i)];
		var s = "function(" + args.join(", ") + ")";
		final ret = type(tf.t);
		if (!approximated)
			s += ":" + ret;
		return s + " " + body(tf.expr);
	}

	/**
		Print one argument declaration. `arg` carries the name and default value,
		`sig` the optionality and declared type; either may be `null` (an interface
		method has no body to take names from, a closure has no separate signature).
	**/
	public function argDecl(arg:Null<HxbTFuncArg>, sig:Null<HxbFunArg>, index:Int):String {
		final name = if (arg != null) varName(arg.v) else ident(sig != null && sig.name != "" ? sig.name : "_arg" + index);
		final t = if (sig != null) sig.t else if (arg != null && arg.v.type != null) arg.v.type else null;
		final hint = if (t == null) "" else {
			final s = type(t);
			approximated ? "" : ":" + s;
		}

		if (arg != null && arg.value != null) {
			// Haxe only accepts constants as default values; anything else has to
			// stay a plain optional argument.
			switch (arg.value.expr) {
				case TConst(c): return name + hint + " = " + constant(c);
				case _: return "?" + name + hint;
			}
		}
		return ((sig != null && sig.opt) ? "?" : "") + name + hint;
	}

	/** An expression used as the left-hand side of `.`, `[…]` or a call. **/
	function target(e:HxbTypedExpr):String {
		return switch (e.expr) {
			case TConst(TInt(_)) | TConst(TFloat(_)): "(" + expr(e) + ")";
			case _: expr(e);
		}
	}

	function varDecl(v:HxbVar, ev:Null<HxbTypedExpr>):String {
		var s = "var " + varName(v);
		if (v.type != null) {
			final t = type(v.type);
			if (!approximated)
				s += ":" + t;
		}
		if (ev != null)
			s += " = " + expr(ev);
		return s;
	}

	function objectDecl(fields:Array<HxbTObjectField>):String {
		if (fields.length == 0)
			return "{}";
		final parts = [
			for (f in fields) {
				final key = (f.quotes == DoubleQuotes || !isIdent(f.name)) ? escapeString(f.name) : f.name;
				key + ": " + expr(f.expr);
			}
		];
		return "{ " + parts.join(", ") + " }";
	}

	/**
		A switch whose patterns are all constants maps straight onto Haxe's own
		`switch`. Anything else becomes an if/else chain, so the output never
		depends on how Haxe would re-read an arbitrary expression as a pattern.
	**/
	function switchExpr(subject:HxbTypedExpr, cases:Array<HxbTCase>, edef:Null<HxbTypedExpr>):String {
		var allConst = true;
		for (c in cases)
			for (p in c.patterns)
				switch (p.expr) {
					case TConst(_):
					case _: allConst = false;
				}

		final out = new StringBuf();
		if (allConst) {
			out.add("switch (" + expr(subject) + ") {\n");
			indent++;
			for (c in cases)
				out.add(pad() + "case " + [for (p in c.patterns) expr(p)].join(", ") + ": " + expr(c.expr) + ";\n");
			if (edef != null)
				out.add(pad() + "default: " + expr(edef) + ";\n");
			indent--;
			out.add(pad() + "}");
			return out.toString();
		}

		final tmp = "_hx_switch" + (tmpCount++);
		out.add("{\n");
		indent++;
		out.add(pad() + "var " + tmp + " = " + expr(subject) + ";\n");
		out.add(pad());
		var first = true;
		for (c in cases) {
			final cond = [for (p in c.patterns) tmp + " == " + expr(p)].join(" || ");
			out.add((first ? "" : " else ") + "if (" + cond + ") " + expr(c.expr));
			first = false;
		}
		if (edef != null)
			out.add(first ? expr(edef) : " else " + expr(edef));
		out.add(";\n");
		indent--;
		out.add(pad() + "}");
		return out.toString();
	}

	function tryExpr(e:HxbTypedExpr, catches:Array<HxbTCatch>):String {
		final out = new StringBuf();
		out.add("try " + expr(e));
		for (c in catches)
			out.add(" catch (" + varName(c.v) + ":" + (c.v.type == null ? "Dynamic" : typeOr(c.v.type, "Dynamic")) + ") " + expr(c.expr));
		return out.toString();
	}

	function castExpr(e:HxbTypedExpr, m:Null<HxbModuleTypeRef>):String {
		return switch (m) {
			// The two-argument form is a safe cast and only accepts a class.
			case MTClass(c): "cast(" + expr(e) + ", " + typePath(c) + ")";
			case _: "(cast " + expr(e) + ")";
		}
	}

	function fieldName(fa:HxbFieldAccess):String {
		return switch (fa) {
			case FInstance(_, _, cf) | FStatic(_, cf) | FClosureInstance(_, _, cf): cf.name == null ? "_" : cf.name;
			case FAnon(cf) | FClosureAnon(cf): cf.name;
			case FEnum(_, ef): ef.name;
			case FDynamic(s): s;
		}
	}

	function moduleType(m:HxbModuleTypeRef):String {
		return switch (m) {
			case MTClass(c) | MTEnum(c) | MTAbstract(c) | MTTypedef(c) | MTUnknown(c): typePath(c);
		}
	}

	// ------------------------------------------------------------------ types

	/** Render a type instance as Haxe, or `fallback` if it had to be approximated. **/
	public function typeOr(t:HxbType, fallback:String):String {
		final s = type(t);
		return approximated ? fallback : s;
	}

	/** Render a type instance as Haxe, resetting and then setting `approximated`. **/
	public function type(t:HxbType):String {
		approximated = false;
		anonStack = [];
		return renderType(t);
	}

	function renderType(t:HxbType):String {
		return switch (t) {
			case TMono(_):
				approximated = true;
				"Dynamic";
			case TTypeParam(scope, index):
				final scoped = switch (scope) {
					case TPSType: typeParams;
					case TPSField: fieldParams;
					// Local function parameters are referenced by index into the
					// owning variable's `extra`, which carries no names.
					case TPSLocal: [];
				}
				if (index >= 0 && index < scoped.length) scoped[index] else {
					approximated = true;
					"Dynamic";
				}
			case TUnboundTypeParam(p): p.name;
			case TDynamicAny: "Dynamic";
			case TDynamic(t2): "Dynamic<" + renderType(t2) + ">";
			case TClassStatic(c): "Class<" + typePath(c) + ">";
			case TEnumStatic(e): "Enum<" + typePath(e) + ">";
			case TAbstractStatic(_) | TExprType(_):
				approximated = true;
				"Dynamic";
			case TFun(args, ret): "(" + [for (a in args) funArg(a)].join(", ") + ") -> " + renderType(ret);
			case TInst(c, params) | TEnum(c, params) | TType(c, params) | TAbstract(c, params): typePath(c) + typeArgs(params);
			case TAnon(anon): renderAnon(anon);
			case TVoid: "Void";
			case TInt: "Int";
			case TFloat: "Float";
			case TBool: "Bool";
			case TString: "String";
		}
	}

	function funArg(a:HxbFunArg):String {
		return (a.opt ? "?" : "") + ident(a.name == null || a.name == "" ? "_" : a.name) + ":" + renderType(a.t);
	}

	function renderAnon(anon:HxbAnon):String {
		// Anonymous structures may be shared and self-referential.
		if (anonStack.indexOf(anon) != -1) {
			approximated = true;
			return "Dynamic";
		}
		anonStack.push(anon);
		final fields = [for (cf in anon.fields) ident(cf.name) + ":" + renderType(cf.type)];
		final s = switch (anon.status) {
			case AExtend(types): "{ " + [for (t in types) "> " + renderType(t)].concat(fields).join(", ") + " }";
			case _: fields.length == 0 ? "{}" : "{ " + fields.join(", ") + " }";
		}
		anonStack.pop();
		return s;
	}

	/** Render `<A, B>` type arguments, or the empty string if there are none. **/
	public function typeArgs(params:Array<HxbType>):String {
		return params.length == 0 ? "" : "<" + [for (p in params) renderType(p)].join(", ") + ">";
	}

	/** Like `typeArgs`, but drops the whole list if any argument is unresolved. **/
	public function knownTypeArgs(params:Array<HxbType>):String {
		if (params.length == 0)
			return "";
		final saved = approximated;
		final rendered = [];
		for (p in params) {
			final s = type(p);
			if (approximated) {
				approximated = saved;
				return "";
			}
			rendered.push(s);
		}
		approximated = saved;
		return "<" + rendered.join(", ") + ">";
	}

	/** Render a type parameter declaration list, `<A, B:Constraint>`. **/
	public function paramDecl(params:Array<HxbTypeParam>):String {
		if (params.length == 0)
			return "";
		final parts = [];
		for (p in params) {
			var s = p.name;
			final rendered = [];
			for (c in p.constraints) {
				final t = type(c);
				if (approximated) {
					rendered.resize(0);
					break;
				}
				rendered.push(t);
			}
			if (rendered.length > 0)
				s += ":" + rendered.join(" & ");
			parts.push(s);
		}
		return "<" + parts.join(", ") + ">";
	}

	/**
		A fully qualified reference to a module type.

		`TypePath.dotPath()` already is the Haxe path — including the synthetic
		packages the compiler puts module-level fields and abstract implementations
		in — with `StdTypes` the one exception, since its members are top level.
	**/
	public static function typePath(tp:TypePath):String {
		if (tp.pack.length == 0 && tp.moduleName == "StdTypes")
			return tp.name;
		return tp.dotPath();
	}

	// ------------------------------------------------------------ identifiers

	public static function constant(c:HxbTConstant):String {
		return switch (c) {
			case TNull: "null";
			case TThis: "this";
			case TSuper: "super";
			case TBool(b): b ? "true" : "false";
			case TInt(i): Std.string(i);
			case TFloat(s): s;
			case TString(s): escapeString(s);
		}
	}

	/** Whether `s` can be written as-is in Haxe source. **/
	public static function isIdent(s:String):Bool {
		if (s == null || s.length == 0)
			return false;
		for (i in 0...s.length) {
			final c = s.charCodeAt(i);
			final ok = (c >= "a".code && c <= "z".code)
				|| (c >= "A".code && c <= "Z".code)
				|| c == "_".code
				|| (i > 0 && c >= "0".code && c <= "9".code);
			if (!ok)
				return false;
		}
		return KEYWORDS.indexOf(s) == -1;
	}

	/** `s` if it is a usable identifier, otherwise an escaped version of it. **/
	public static function ident(s:String):String {
		return isIdent(s) ? s : "_hx_" + sanitize(s);
	}

	/**
		The name to use for a local. The compiler already renames shadowed locals
		for targets that declare `NoShadowing`, so only names that are not legal
		Haxe identifiers need rewriting — `this` inside an abstract implementation,
		mostly. The variable id keeps those unique.
	**/
	public static function varName(v:HxbVar):String {
		return isIdent(v.name) ? v.name : "_hx_" + sanitize(v.name) + "_" + v.id;
	}

	static function sanitize(s:String):String {
		final out = new StringBuf();
		for (i in 0...s.length) {
			final c = s.charCodeAt(i);
			final ok = (c >= "a".code && c <= "z".code) || (c >= "A".code && c <= "Z".code) || c == "_".code || (c >= "0".code && c <= "9".code);
			out.add(ok ? s.charAt(i) : "_");
		}
		return out.toString();
	}

	/** Quote and escape `s` as a Haxe double-quoted (non-interpolating) string. **/
	public static function escapeString(s:String):String {
		final out = new StringBuf();
		out.add("\"");
		for (i in 0...s.length) {
			final c = s.charCodeAt(i);
			switch (c) {
				case "\\".code: out.add("\\\\");
				case "\"".code: out.add("\\\"");
				case "\n".code: out.add("\\n");
				case "\r".code: out.add("\\r");
				case "\t".code: out.add("\\t");
				case _ if (c < 0x20): out.add("\\x" + StringTools.hex(c, 2));
				case _: out.add(s.charAt(i));
			}
		}
		out.add("\"");
		return out.toString();
	}

	public static function binop(op:HxbBinop):String {
		return switch (op) {
			case OpAdd: "+";
			case OpMult: "*";
			case OpDiv: "/";
			case OpSub: "-";
			case OpAssign: "=";
			case OpEq: "==";
			case OpNotEq: "!=";
			case OpGt: ">";
			case OpGte: ">=";
			case OpLt: "<";
			case OpLte: "<=";
			case OpAnd: "&";
			case OpOr: "|";
			case OpXor: "^";
			case OpBoolAnd: "&&";
			case OpBoolOr: "||";
			case OpShl: "<<";
			case OpShr: ">>";
			case OpUShr: ">>>";
			case OpMod: "%";
			case OpInterval: "...";
			case OpArrow: "=>";
			case OpIn: "in";
			case OpNullCoal: "??";
			case OpAssignOp(op2): binop(op2) + "=";
		}
	}

	public static function unop(op:HxbUnop):String {
		return switch (op) {
			case OpIncrement: "++";
			case OpDecrement: "--";
			case OpNot: "!";
			case OpNeg: "-";
			case OpNegBits: "~";
			case OpSpread: "...";
		}
	}
}
