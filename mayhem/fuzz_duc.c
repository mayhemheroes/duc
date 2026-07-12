/*
 * fuzz_duc.c — in-process libFuzzer harness for duc's database "info" read path.
 *
 * This drives the exact code path of `duc info -d <file>` (src/duc/cmd-info.c:info_db):
 * open a duc index database read-only and iterate every stored index report, exercising
 * the on-disk deserialization in src/libduc/{duc,db-tokyo,dir,buffer,varint}.c — the same
 * untrusted-input parsing the original raw-CLI target fuzzed (target name preserved: "duc").
 *
 * The tokyocabinet backend opens a database BY PATH, so the fuzz bytes are written to a
 * per-process temp file that duc then opens. Seed corpus: real duc index DBs shipped in
 * testing/dbs/ (see mayhem/duc/testsuite).
 */
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>

#include "duc.h"

/*
 * `duc info` is an allocate-and-exit batch tool: it opens a DB, reads reports, and exits.
 * Leak reports from the uninstrumented tokyocabinet backend on malformed input are not duc
 * defects, so disable LSan here (allowed for batch tools). ASan/UBSan on duc's own code
 * (use-after-free, OOB reads in the deserializer) still halt and are caught by Mayhem.
 */
__attribute__((weak)) const char *__asan_default_options(void)
{
	return "detect_leaks=0";
}

static char db_path[256];

__attribute__((constructor))
static void fuzz_init(void)
{
	snprintf(db_path, sizeof db_path, "/tmp/duc_fuzz_%d.db", (int)getpid());
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	/* Materialize the fuzz input as a file duc/tokyocabinet can open by path. */
	int fd = open(db_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
	if (fd < 0) return 0;
	size_t off = 0;
	while (off < size) {
		ssize_t w = write(fd, data + off, size - off);
		if (w <= 0) break;
		off += (size_t)w;
	}
	close(fd);

	duc *duc = duc_new();
	if (duc == NULL) {
		unlink(db_path);
		return 0;
	}
	duc_set_log_level(duc, DUC_LOG_FTL);

	if (duc_open(duc, db_path, DUC_OPEN_RO) == DUC_OK) {
		struct duc_index_report *report;
		size_t i = 0;
		while ((report = duc_get_report(duc, i)) != NULL) {
			duc_index_report_free(report);
			if (++i > 1000000) break;  /* guard against a corrupt, huge report count */
		}
		duc_close(duc);
	}

	duc_del(duc);
	unlink(db_path);
	return 0;
}
