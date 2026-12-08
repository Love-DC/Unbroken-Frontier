extends RefCounted

## Machine-readable contract shared by the Godot regression drivers.
## The runner supplies --uf-suite-id=<id> after the command-line "--" separator.
## A direct scene run remains usable, but its "direct" id will not satisfy a
## named runner invocation.
static func finish(total: int, passed: int, failed: int, reported_ok: bool) -> int:
	var suite_id: String = "direct"
	for arg in OS.get_cmdline_user_args():
		if str(arg).begins_with("--uf-suite-id="):
			suite_id = str(arg).trim_prefix("--uf-suite-id=")
			break
	var counts_valid: bool = total > 0 and passed >= 0 and failed >= 0 \
		and passed + failed == total
	var ok: bool = reported_ok and counts_valid and failed == 0
	print("[UF_SUITE_RESULT] suite=%s total=%d passed=%d failed=%d ok=%s" % [
		suite_id, total, passed, failed, str(ok),
	])
	return 0 if ok else 1
