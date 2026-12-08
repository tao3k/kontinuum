;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware-Only Process RSS OS Probe FFI (`csrc/ffi-platform.ss`, ADR-0198).
;;;
;;; All Metal PSO qualification, 0-ULP candidate evaluation, generated shader
;;; AST digest verification, and Metal capability dispatch migrated into pure
;;; Gerbil/Gambit Scheme (`runtime/inference-engine/metal-evaluator.ss`) driven
;;; strictly through the blind 256B GPU tape actuator (`csrc/ffi-gpu-device.ss`).
;;; Retains strictly the 1 zero-fork OS process RSS syscall (`proc_pidinfo` / `/proc`).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-platform#"
  (headers "<stdint.h>")
  (decls
    "#if defined(__APPLE__)
      #include <libproc.h>
     #elif defined(__linux__)
      #include <fcntl.h>
      #include <stdio.h>
      #include <unistd.h>
     #endif
     static uint64_t kont_proc_rss_bytes_shim(int32_t pid) {
       if (pid <= 0) return 0ULL;
       #if defined(__APPLE__)
         struct proc_taskinfo pti;
         int nb = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &pti, (int)sizeof(pti));
         return (nb == (int)sizeof(pti)) ? (uint64_t)pti.pti_resident_size : 0ULL;
       #elif defined(__linux__)
         char path[64], buf[128];
         snprintf(path, sizeof(path), \"/proc/%d/statm\", pid);
         int fd = open(path, O_RDONLY);
         if (fd < 0) return 0ULL;
         ssize_t n = read(fd, buf, sizeof(buf) - 1u);
         close(fd);
         if (n <= 0) return 0ULL;
         buf[n] = '\\0';
         unsigned long sp = 0, rp = 0;
         if (sscanf(buf, \"%lu %lu\", &sp, &rp) == 2) {
           long ps = sysconf(_SC_PAGESIZE);
           return (ps > 0) ? ((uint64_t)rp * (uint64_t)ps) : 0ULL;
         }
         return 0ULL;
       #else
         return 0ULL;
       #endif
     }")
  (fns
    ;; Zero-fork Kernel Process RSS Probe for FunFlow Watchdog (1)
    (c-kont-substrate-process-rss-bytes (int32) unsigned-int64 "kont_proc_rss_bytes_shim")))
