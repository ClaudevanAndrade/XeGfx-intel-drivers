// Issue 32: a process hands a shared MTLBuffer's memory to another one and ends first. The driver maps buffers by physical
// address, so macOS does not know that the second process still uses the pages when the driver gives them back.
//   copia-viva comum   the same steps with ordinary memory: safe, the reader must go on seeing the data
//   copia-viva intel   with a buffer of the Intel GPU: CAN PANIC THE MAC (pmap_recycle_page: page is referenced). Asks first
// The reader maps the copy read-only, so nothing it does can write to a page that already has another owner.
// clang -fobjc-arc -O1 -framework Metal -framework Foundation g15/medir/copia-viva.m -o out/copia-viva
#import <Metal/Metal.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <spawn.h>
#include <sys/event.h>
extern char **environ;
#define SIZE (128ull << 20)	/* the most one entry covers of ordinary memory; over the driver's 64 MB pool, so that the blocks do go back to macOS */
static int gLog = -1;
static void say(const char *f, ...) {
	char b[400]; va_list v; va_start(v, f); int n = vsnprintf(b, sizeof b, f, v); va_end(v);
	write(1, b, n); if (gLog >= 0) { write(gLog, b, n); fcntl(gLog, F_FULLFSYNC); }	/* on the disk before a panic */
}
static uint64_t want(uint64_t page) { return 0xC09A000000000000ull ^ (page * 0x9E3779B97F4A7C15ull); }
static void look(const char *when, const uint8_t *p) {
	uint64_t same = 0, zero = 0, other = 0;
	for (uint64_t i = 0; i < SIZE / 4096; i++) { uint64_t v = *(volatile const uint64_t *)(p + i * 4096); if (v == want(i)) same++; else if (!v) zero++; else other++; }
	say("  leitor, %-28s paginas certas %llu, zeradas %llu, com dados de outro %llu\n", when, same, zero, other);
}
static int reader(int ready, pid_t parent) {
	mach_port_array_t a = NULL; mach_msg_type_number_t n = 0; mach_vm_address_t at = 0;
	int q = kqueue(); struct kevent e; EV_SET(&e, parent, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, 0);
	if (kevent(q, &e, 1, NULL, 0, NULL) || mach_ports_lookup(mach_task_self(), &a, &n) || n < 1 || !a[0]) { say("  leitor: nao recebeu a memoria\n"); return 1; }
	kern_return_t k = mach_vm_map(mach_task_self(), &at, SIZE, 0, VM_FLAGS_ANYWHERE, a[0], 0, FALSE, VM_PROT_READ, VM_PROT_READ, VM_INHERIT_NONE);
	if (k) { say("  leitor: o macOS nao deixou mapear a copia (%s)\n", mach_error_string(k)); return 1; }
	look("dono vivo:", (const uint8_t *)at);
	write(ready, "x", 1);
	struct timespec t = { 20, 0 }; if (kevent(q, NULL, 0, &e, 1, &t) != 1) { say("  leitor: o dono nao saiu\n"); return 1; }
	say("  dono saiu\n"); usleep(300000); look("0,3 s depois:", (const uint8_t *)at); sleep(2); look("2,3 s depois:", (const uint8_t *)at);
	mach_vm_deallocate(mach_task_self(), at, SIZE); say("  leitor soltou a copia. Fim, sem panic\n"); return 0;
}
int main(int c, char **v) { @autoreleasepool {
	char *lp = getenv("COPIA_LOG"); if (lp) gLog = open(lp, O_WRONLY | O_CREAT | O_APPEND, 0644);
	if (c == 4 && !strcmp(v[1], "leitor")) return reader(atoi(v[2]), atoi(v[3]));
	bool intel = c == 2 && !strcmp(v[1], "intel"); if (!intel && !(c == 2 && !strcmp(v[1], "comum"))) { puts("uso: copia-viva comum | intel"); return 2; }
	void *p = NULL; id<MTLBuffer> b = nil;
	if (intel) {
		char s[16] = ""; printf("Isto pode derrubar o Mac na hora. Salve tudo e feche os apps.\nPara rodar, digite sim e aperte Enter: "); fflush(stdout);
		if (!fgets(s, sizeof s, stdin) || strcasecmp(s, "sim\n")) { puts("cancelado"); return 3; }
		sync();
		for (id<MTLDevice> d in MTLCopyAllDevices()) if ([d.name containsString:@"Intel"]) b = [d newBufferWithLength:SIZE options:MTLResourceStorageModeShared];
		p = b.contents;
	} else { mach_vm_address_t a = 0; if (!mach_vm_allocate(mach_task_self(), &a, SIZE, VM_FLAGS_ANYWHERE)) p = (void *)a; }
	if (!p) { puts("sem memoria"); return 1; }
	for (uint64_t i = 0; i < SIZE / 4096; i++) *(uint64_t *)((uint8_t *)p + i * 4096) = want(i);
	memory_object_size_t s = SIZE; mach_port_t h = 0; int fd[2]; char pid[16], out[16], x; pid_t kid;
	kern_return_t k = mach_make_memory_entry_64(mach_task_self(), &s, (mach_vm_address_t)p, VM_PROT_READ, &h, 0);
	if (k || s < SIZE || mach_ports_register(mach_task_self(), &h, 1) || pipe(fd)) { say("nao deu para passar a memoria (%s, %llu)\n", mach_error_string(k), (unsigned long long)s); return 1; }
	snprintf(pid, sizeof pid, "%d", getpid()); snprintf(out, sizeof out, "%d", fd[1]);
	char *av[] = { v[0], "leitor", out, pid, NULL };
	say("%s, 128 MB\n", intel ? "buffer da Intel" : "memoria comum");
	if (posix_spawn(&kid, v[0], NULL, NULL, av, environ)) { puts("leitor nao abriu"); return 1; }
	close(fd[1]); if (read(fd[0], &x, 1) != 1) { say("o leitor desistiu; nada foi provocado\n"); return 1; }
	say("  dono vai sair agora, com a copia ainda em uso\n");
	_exit(0);
} }
