package haxe2;

import sys.io.File;
import haxe.macro.PlatformConfig;
import haxe.macro.Context;
import haxe.io.Path;
import haxe.macro.Compiler;
import sys.FileSystem;
import haxe.hxb.WriterConfig;

class Init {
    // --custom-target go=output
    public static function init() {
        var anyPath = {
            pack: ["go"],
            name: "InitRandomPackage"
        };
		var newConfig: PlatformConfig = {
			staticTypeSystem: false,
			sys: true,
			capturePolicy: None,
			padNulls: true,
			addFinalReturn: false,
			overloadFunctions: false,
			reservedTypePaths: [],
			supportsFunctionEquality: true,
			usesUtf16: true,
			thisBeforeSuper: false,
			supportsThreads: false,
			supportsUnicode: true,
			supportsRestArgs: true,
			exceptions: {
				nativeThrows: [anyPath],
				nativeCatches: [anyPath],
				avoidWrapping: true,
				wildcardCatch: anyPath,
				baseThrow: anyPath,
			},
			scoping: {
				scope: BlockScope,
				flags: [
					VarHoisting,
					NoShadowing
				],
			},
			supportsAtomics: true
		}

		Compiler.setPlatformConfiguration(newConfig);

		if (Context.defined("display") || Context.defined("times.macro")) {
			return;
		}

        var output = Compiler.getOutput();
		var absoluteOutput = Path.isAbsolute(output) ? output : Path.join([ Sys.getCwd(), output ]);

		var archiveOutput = Path.join([ absoluteOutput, "target.hxb" ]);
        var sourceOutput = Path.join([ absoluteOutput, "main" ]);

		// Modules whose source file lives here are standard library: they are
		// referenced by their real paths instead of being regenerated.
		var stdDirectory = Path.directory(Context.resolvePath("StdTypes.hx"));

        var hxbConf: WriterConfig = {
			archivePath: archiveOutput,
			targetConfig: {
				generate: true,
				generateDocumentation: true
			}
		};
		
		Compiler.setHxbWriterConfiguration(hxbConf);
		

		Context.onAfterGenerate(() -> {
			if (!FileSystem.exists(archiveOutput)) {
				trace("cannot find HXB! something went wrong, perhaps the onAfterGenerate callback fired too early?");
				return;
			}

			if (!FileSystem.exists(sourceOutput)) {
				FileSystem.createDirectory(sourceOutput);
			}

			final mainClass = Compiler.getConfiguration().mainClass;
			final mainClassName = mainClass.pack.length > 0 ? '${mainClass.pack.join(".")}.${mainClass.name}' : '${mainClass.name}';

			if (!Context.defined("no-compilation")) {
				CustomTargetCompiler.exec(archiveOutput, sourceOutput, stdDirectory, mainClassName);
			}
		});
    }
}