;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware/OS-Only Domain FFI (`csrc/ffi-shm.ss`, ADR-0198):
;;;   - 5 minimal domain-agnostic POSIX `mmap` OS syscall primitives
;;;     (file-backed `MAP_SHARED` cross-process page sharing and anonymous
;;;     page-aligned `MAP_PRIVATE | MAP_ANON` VM staging buffers).
;;;   - 3 Apple Silicon OS `sysctl`/Mach QoS probes (self-contained OS syscalls).
;;;   - 1 Host hardware/process telemetry OS probe (`c-kont-host-telemetry-u64`).
;;;
;;; Zero dependencies on `csrc/core/` (100% self-contained POSIX/Darwin syscalls).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-shm#"
  (headers "<fcntl.h>" "<stdatomic.h>" "<stdint.h>" "<stdio.h>" "<string.h>"
           "<sys/mman.h>" "<sys/resource.h>" "<sys/stat.h>" "<unistd.h>"
           "kont_silicon_concurrency.h")
  (decls
    "#if defined(__APPLE__)
      #include <mach/mach.h>
      #include <pthread.h>
      #include <pthread/qos.h>
      #include <sys/sysctl.h>
      static int32_t shm_sysctl_u64(const char *name, uint64_t *out) {
        uint64_t v = 0ULL; size_t sz = sizeof(v);
        if (sysctlbyname(name, &v, &sz, NULL, 0) == 0 && sz == sizeof(v)) { *out = v; return 1; }
        uint32_t v32 = 0u; size_t sz32 = sizeof(v32);
        if (sysctlbyname(name, &v32, &sz32, NULL, 0) == 0 && sz32 == sizeof(v32)) { *out = (uint64_t)v32; return 1; }
        return 0;
      }
     #endif"
    "static int32_t kont_mmap_open_shim(const char *path, uint64_t total_bytes, int32_t mode, ___SCMOBJ out_u64) {
      if ((size_t)___U64VECTORSIZE(out_u64) < 2u) return 0;
      uint64_t *op = ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR));
      if (mode == 2) {
        long ps = sysconf(_SC_PAGESIZE);
        uint64_t pg = (ps > 0) ? (uint64_t)ps : 4096ULL;
        uint64_t req = (total_bytes == 0ULL) ? pg : total_bytes;
        uint64_t sz = ((req + pg - 1ULL) / pg) * pg;
        void *p = mmap(NULL, (size_t)sz, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (p == MAP_FAILED) return 0;
        op[0] = (uint64_t)(uintptr_t)p; op[1] = sz;
        return 1;
      }
      if (!path || !path[0]) return 0;
      int do_create = (mode == 1);
      int fd = do_create ? open(path, O_RDWR | O_CREAT | O_TRUNC, 0600) : open(path, O_RDWR, 0);
      if (fd < 0) return 0;
      uint64_t sz = total_bytes;
      if (do_create) {
        if (sz == 0ULL || ftruncate(fd, (off_t)sz) != 0) { close(fd); unlink(path); return 0; }
      } else {
        struct stat st;
        if (fstat(fd, &st) != 0 || st.st_size <= 0) { close(fd); return 0; }
        sz = (uint64_t)st.st_size;
      }
      void *p = mmap(NULL, (size_t)sz, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
      close(fd);
      if (p == MAP_FAILED) { if (do_create) unlink(path); return 0; }
      op[0] = (uint64_t)(uintptr_t)p; op[1] = sz;
      return 1;
    }"
    "static void kont_mmap_close_shim(uint64_t addr, uint64_t total_bytes, const char *path, int32_t do_unlink) {
      if (addr != 0ULL && total_bytes > 0ULL) munmap((void*)(uintptr_t)addr, (size_t)total_bytes);
      if (do_unlink && path && path[0]) unlink(path);
    }"
    "static uint64_t kont_mmap_atomic_u64_shim(uint64_t addr, uint64_t off, int32_t op, uint64_t expected, uint64_t desired) {
      if (addr == 0ULL) return 0ULL;
      _Atomic uint64_t *p = (_Atomic uint64_t *)((uint8_t *)(uintptr_t)addr + (size_t)off);
      if (op == 0) return atomic_load_explicit(p, memory_order_acquire);
      if (op == 1) { atomic_store_explicit(p, desired, memory_order_release); return desired; }
      if (op == 2) { uint64_t exp = expected; atomic_compare_exchange_strong_explicit(p, &exp, desired, memory_order_acq_rel, memory_order_acquire); return exp; }
      if (op == 3) return atomic_fetch_add_explicit(p, desired, memory_order_relaxed);
      return 0ULL;
    }"
    "static int32_t kont_mmap_copy_u8_shim(uint64_t addr, uint64_t off, ___SCMOBJ u8v, uint32_t u8off, uint32_t len, int32_t dir) {
      if (addr == 0ULL) return 0;
      if (len == 0u) return 1;
      uint8_t *mp = (uint8_t *)(uintptr_t)addr + (size_t)off;
      if (dir == 2) { memset(mp, (int)(u8off & 0xFFu), (size_t)len); return 1; }
      size_t vlen = (size_t)___U8VECTORSIZE(u8v);
      if ((size_t)u8off > vlen || (size_t)len > vlen - (size_t)u8off) return 0;
      uint8_t *vp = ___CAST(uint8_t*, ___BODY_AS(u8v, ___tU8VECTOR)) + (size_t)u8off;
      if (dir == 0) memcpy(mp, vp, (size_t)len);
      else if (dir == 1) memcpy(vp, mp, (size_t)len);
      else return 0;
      return 1;
    }"
    "static void kont_mmap_memcpy_addr_shim(uint64_t dst, uint64_t src, uint64_t len) {
      if (dst != 0ULL && src != 0ULL && len > 0ULL) memcpy((void*)(uintptr_t)dst, (const void*)(uintptr_t)src, (size_t)len);
    }"
    "static int32_t kont_sil_probe_u64_shim(___SCMOBJ out12) {
      if ((size_t)___U64VECTORSIZE(out12) < 12u) return 0;
      uint64_t *o = ___CAST(uint64_t*, ___BODY_AS(out12, ___tU64VECTOR));
      long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
      uint64_t total = (ncpu > 0) ? (uint64_t)ncpu : 1ULL;
      long pgsz = sysconf(_SC_PAGESIZE);
      uint64_t page_b = (pgsz > 0) ? (uint64_t)pgsz : 4096ULL;
      o[0] = total; o[1] = total; o[2] = 0ULL;
      o[3] = (total >= KONT_PLATFORM_DEFAULT_P_CPUS_PER_L2) ? KONT_PLATFORM_DEFAULT_P_CPUS_PER_L2 : total;
      o[4] = 0ULL; o[5] = KONT_PLATFORM_CACHELINE_BYTES; o[6] = page_b;
      o[7] = KONT_PLATFORM_DEFAULT_P_L2_BYTES; o[8] = KONT_PLATFORM_DEFAULT_E_L2_BYTES;
      o[9] = KONT_PLATFORM_DEFAULT_P_L1D_BYTES; o[10] = KONT_PLATFORM_DEFAULT_E_L1D_BYTES;
      o[11] = 0ULL;
      #if KONT_PLATFORM_IS_APPLE_SILICON
        uint64_t v = 0ULL;
        if (shm_sysctl_u64(\"hw.physicalcpu\", &v) && v > 0ULL) o[0] = v;
        if (shm_sysctl_u64(\"hw.perflevel0.physicalcpu\", &v) && v > 0ULL) o[1] = v; else o[1] = o[0];
        if (shm_sysctl_u64(\"hw.perflevel1.physicalcpu\", &v)) o[2] = v;
        if (shm_sysctl_u64(\"hw.perflevel0.cpusperl2\", &v) && v > 0ULL) o[3] = v;
        if (shm_sysctl_u64(\"hw.perflevel1.cpusperl2\", &v)) o[4] = v;
        if (shm_sysctl_u64(\"hw.cachelinesize\", &v) && v > 0ULL) o[5] = v;
        if (shm_sysctl_u64(\"hw.pagesize\", &v) && v > 0ULL) o[6] = v;
        if (shm_sysctl_u64(\"hw.perflevel0.l2cachesize\", &v) && v > 0ULL) o[7] = v;
        if (shm_sysctl_u64(\"hw.perflevel1.l2cachesize\", &v)) o[8] = v;
        if (shm_sysctl_u64(\"hw.perflevel0.l1dcachesize\", &v) && v > 0ULL) o[9] = v;
        if (shm_sysctl_u64(\"hw.perflevel1.l1dcachesize\", &v)) o[10] = v;
        if (shm_sysctl_u64(\"hw.memsize\", &v)) o[11] = v;
      #elif defined(_SC_PHYS_PAGES)
        long pp = sysconf(_SC_PHYS_PAGES);
        if (pp > 0) o[11] = (uint64_t)pp * page_b;
      #endif
      return 1;
    }"
    "static int32_t kont_sil_apply_qos_shim(uint32_t lane_kind) {
      #if KONT_PLATFORM_HAS_MACH_QOS
        qos_class_t qc = (lane_kind == KONT_LANE_HOT_P_CORE) ? QOS_CLASS_USER_INTERACTIVE :
                         (lane_kind == KONT_LANE_BG_E_CORE) ? QOS_CLASS_BACKGROUND : QOS_CLASS_USER_INITIATED;
        return (pthread_set_qos_class_self_np(qc, 0) == 0) ? 1 : 0;
      #else
        (void)lane_kind; return 0;
      #endif
    }"
    "static uint32_t kont_sil_cur_qos_shim(void) {
      #if KONT_PLATFORM_HAS_MACH_QOS
        qos_class_t qc = QOS_CLASS_UNSPECIFIED; int rel = 0;
        return (pthread_get_qos_class_np(pthread_self(), &qc, &rel) == 0) ? (uint32_t)qc : 0u;
      #else
        return 0u;
      #endif
    }"
    "static int32_t kont_host_telemetry_u64_shim(___SCMOBJ out12) {
      if ((size_t)___U64VECTORSIZE(out12) < 12u) return 0;
      uint64_t *o = ___CAST(uint64_t*, ___BODY_AS(out12, ___tU64VECTOR));
      long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
      uint64_t tot_c = (ncpu > 0) ? (uint64_t)ncpu : 1ULL;
      uint64_t pcore = tot_c, ecore = 0ULL, ram_mb = 4096ULL, cl_b = 64ULL, l2_kb = 1024ULL;
      uint64_t avail_b = 0ULL, pres = 0ULL, rss_kb = 0ULL, peak_kb = 0ULL;
      struct rusage ru;
      if (getrusage(RUSAGE_SELF, &ru) == 0) {
        #if defined(__APPLE__)
          peak_kb = (uint64_t)ru.ru_maxrss / 1024ULL;
        #else
          peak_kb = (uint64_t)ru.ru_maxrss;
        #endif
      }
      #if defined(__APPLE__)
        uint64_t v = 0ULL;
        if (shm_sysctl_u64(\"hw.logicalcpu\", &v) && v > 0ULL) tot_c = v;
        if (shm_sysctl_u64(\"hw.perflevel0.physicalcpu\", &v) && v > 0ULL) pcore = v; else pcore = tot_c;
        if (shm_sysctl_u64(\"hw.perflevel1.physicalcpu\", &v)) ecore = v;
        if (shm_sysctl_u64(\"hw.memsize\", &v) && v > 0ULL) ram_mb = v / (1024ULL * 1024ULL);
        if (shm_sysctl_u64(\"hw.cachelinesize\", &v) && v >= 32ULL && v <= 512ULL) cl_b = v;
        if (shm_sysctl_u64(\"hw.perflevel0.l2cachesize\", &v) && v > 0ULL) l2_kb = v / 1024ULL;
        else if (shm_sysctl_u64(\"hw.l2cachesize\", &v) && v > 0ULL) l2_kb = v / 1024ULL;
        vm_size_t psz = 0; mach_port_t host = mach_host_self();
        if (host_page_size(host, &psz) == KERN_SUCCESS && psz >= 4096u) {
          vm_statistics64_data_t vm; mach_msg_type_number_t cnt = HOST_VM_INFO64_COUNT;
          if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &cnt) == KERN_SUCCESS)
            avail_b = ((uint64_t)vm.free_count + (uint64_t)vm.inactive_count + (uint64_t)vm.speculative_count + (uint64_t)vm.purgeable_count) * (uint64_t)psz;
        }
        if (shm_sysctl_u64(\"kern.memorystatus_vm_pressure_level\", &v)) pres = (v >= 4ULL) ? 2ULL : ((v >= 2ULL) ? 1ULL : 0ULL);
        task_vm_info_data_t tvm; mach_msg_type_number_t tcnt = TASK_VM_INFO_COUNT;
        if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&tvm, &tcnt) == KERN_SUCCESS && tvm.phys_footprint > 0u)
          rss_kb = (uint64_t)tvm.phys_footprint / 1024ULL;
        else {
          mach_task_basic_info_data_t bi; mach_msg_type_number_t bcnt = MACH_TASK_BASIC_INFO_COUNT;
          if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&bi, &bcnt) == KERN_SUCCESS)
            rss_kb = (uint64_t)bi.resident_size / 1024ULL;
        }
      #elif defined(__linux__)
        long pages = sysconf(_SC_PHYS_PAGES), psz = sysconf(_SC_PAGESIZE);
        if (pages > 0 && psz > 0) ram_mb = ((uint64_t)pages * (uint64_t)psz) / (1024ULL * 1024ULL);
        FILE *f = fopen(\"/proc/meminfo\", \"r\");
        if (f) {
          char line[256]; unsigned long long kb = 0ULL;
          while (fgets(line, sizeof(line), f)) { if (sscanf(line, \"MemAvailable: %llu kB\", &kb) == 1) { avail_b = (uint64_t)kb * 1024ULL; break; } }
          fclose(f);
        }
        FILE *sf = fopen(\"/proc/self/statm\", \"r\");
        if (sf) {
          unsigned long sp = 0, rp = 0;
          if (fscanf(sf, \"%lu %lu\", &sp, &rp) == 2) rss_kb = ((uint64_t)rp * (uint64_t)(psz > 0 ? psz : 4096)) / 1024ULL;
          fclose(sf);
        }
      #endif
      if (avail_b == 0ULL) avail_b = ram_mb * 524288ULL;
      if (rss_kb == 0ULL) rss_kb = peak_kb;
      #if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
        o[0] = 1ULL;
      #else
        o[0] = 0ULL;
      #endif
      o[1] = pcore; o[2] = ecore; o[3] = tot_c; o[4] = ram_mb; o[5] = avail_b;
      o[6] = pres; o[7] = cl_b; o[8] = l2_kb; o[9] = rss_kb; o[10] = peak_kb; o[11] = 0ULL;
      return 1;
    }")
  (fns
    ;; Minimal Domain-Agnostic POSIX mmap OS Primitives (5)
    (c-kont-mmap-open                 (nonnull-char-string unsigned-int64 int32 scheme-object) int32 "kont_mmap_open_shim")
    (c-kont-mmap-close                (unsigned-int64 unsigned-int64 nonnull-char-string int32) void "kont_mmap_close_shim")
    (c-kont-mmap-atomic-u64           (unsigned-int64 unsigned-int64 int32 unsigned-int64 unsigned-int64) unsigned-int64 "kont_mmap_atomic_u64_shim")
    (c-kont-mmap-copy-u8              (unsigned-int64 unsigned-int64 scheme-object unsigned-int32 unsigned-int32 int32) int32 "kont_mmap_copy_u8_shim")
    (c-kont-mmap-memcpy-addr          (unsigned-int64 unsigned-int64 unsigned-int64) void "kont_mmap_memcpy_addr_shim")
    ;; Apple Silicon Platform Topology, Mach QoS & Host Hardware Probes (4)
    (c-kont-silicon-probe-u64         (scheme-object) int32 "kont_sil_probe_u64_shim")
    (c-kont-silicon-apply-lane-qos    (unsigned-int32) int32 "kont_sil_apply_qos_shim")
    (c-kont-silicon-current-qos       () unsigned-int32 "kont_sil_cur_qos_shim")
    (c-kont-host-telemetry-u64        (scheme-object) int32 "kont_host_telemetry_u64_shim")))
