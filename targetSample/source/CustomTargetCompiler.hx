import hxb.Hxb;

/** Regenerate Haxe source from the archive the compiler just wrote. **/
function exec(archiveOutput:String, sourceOutput:String, stdDirectory:String, mainClassName:String) {
	var archive = Hxb.loadArchive(archiveOutput);

	var ctx = new Context(archive, sourceOutput, stdDirectory);
	ctx.build(mainClassName);
}
