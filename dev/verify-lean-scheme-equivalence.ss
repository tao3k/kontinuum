;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-JSON In-Process C-ABI Differential Equivalence Gate
;;; (`dev/verify-lean-scheme-equivalence.ss`).
;;;
;;; Loads Lake-compiled `libKontinuumProofs_DomainEquivalenceOracle.{dylib,so}`
;;; directly into the Gambit Scheme VM via `dlopen`/`dlsym`, initializes the
;;; Lean 4 module once, and verifies 1-to-1 bit-exact input/output equality
;;; between compiled `@[export kont_eq_*]` Lean theorem functions and the live
;;; compiled Gerbil Scheme implementations across 10,000 randomized + boundary
;;; inputs per law (`60,000` direct C-ABI checks, `0` JSON marshaling, `0` drift).

(import (only-in :clan/poo/object .cc)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/device-program-waves wf.)
        (prefix-in :tao3k/kontinuum/models/mtl-graph/features/mcone/interface mc.))

(export main verify-all-lean-scheme-equivalences!)

(declare (block) (standard-bindings) (extended-bindings))

(extern %oracle-load!
        %lean-resync-action
        %lean-adaptive-root-width
        %lean-neural-horizon-depth
        %lean-adaptive-scratch-width
        %lean-ewma-update-bps
        %lean-calibrator-regime)

(begin-foreign
  (namespace ("tao3k/kontinuum/dev/verify-lean-scheme-equivalence#"
              %oracle-load!
              %lean-resync-action
              %lean-adaptive-root-width
              %lean-neural-horizon-depth
              %lean-adaptive-scratch-width
              %lean-ewma-update-bps
              %lean-calibrator-regime))
  (c-declare #<<END-C
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>

typedef void *(*kont_lean_init_fn)(uint8_t);
typedef void  (*kont_lean_void_fn)(void);

static uint64_t (*g_fn_resync)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_root_w)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint8_t) = NULL;
static uint64_t (*g_fn_horizon)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_scratch)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ewma)(uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_regime)(uint64_t, uint64_t, uint64_t) = NULL;

static int kont_oracle_load(const char *leanpoo_path, const char *dylib_path) {
    if (g_fn_resync != NULL) return 1;
    if (leanpoo_path && leanpoo_path[0] != '\0') {
        (void)dlopen(leanpoo_path, RTLD_NOW | RTLD_GLOBAL);
    }
    void *h = dlopen(dylib_path, RTLD_NOW | RTLD_GLOBAL);
    if (!h) {
        fprintf(stderr, "kont_oracle_load dlopen failed (%s): %s\n", dylib_path, dlerror());
        return 0;
    }
    kont_lean_void_fn init_rt = (kont_lean_void_fn)dlsym(h, "lean_initialize_runtime_module");
    if (init_rt) init_rt();
    kont_lean_init_fn init_mod =
        (kont_lean_init_fn)dlsym(h, "initialize_KontinuumProofs_BeyondTransformerEdvm_DomainEquivalenceOracle");
    if (!init_mod) {
        init_mod = (kont_lean_init_fn)dlsym(h, "initialize_BeyondTransformerEdvm_DomainEquivalenceOracle");
    }
    if (!init_mod) {
        fprintf(stderr, "kont_oracle_load missing module initializer in %s\n", dylib_path);
        return 0;
    }
    void *res = init_mod(1);
    kont_lean_void_fn mark_end = (kont_lean_void_fn)dlsym(h, "lean_io_mark_end_init");
    if (mark_end) mark_end();
    (void)res;

    g_fn_resync  = dlsym(h, "kont_eq_resync_action");
    g_fn_root_w  = dlsym(h, "kont_eq_adaptive_root_width");
    g_fn_horizon = dlsym(h, "kont_eq_neural_horizon_depth");
    g_fn_scratch = dlsym(h, "kont_eq_adaptive_scratch_width");
    g_fn_ewma    = dlsym(h, "kont_eq_ewma_update_bps");
    g_fn_regime  = dlsym(h, "kont_eq_calibrator_regime");
    return (g_fn_resync && g_fn_root_w && g_fn_horizon &&
            g_fn_scratch && g_fn_ewma && g_fn_regime) ? 1 : 0;
}

static int64_t kont_call_resync(int so, int es, int cg, int64_t db, int64_t da, int64_t tp) {
    return (int64_t)g_fn_resync((uint8_t)so, (uint8_t)es, (uint8_t)cg,
                                (uint64_t)db, (uint64_t)da, (uint64_t)tp);
}
static int64_t kont_call_root_w(int64_t d, int64_t m, int64_t sc, int64_t pd,
                                int64_t mg, int64_t cm, int64_t nf, int en) {
    return (int64_t)g_fn_root_w((uint64_t)d, (uint64_t)m, (uint64_t)sc, (uint64_t)pd,
                                (uint64_t)mg, (uint64_t)cm, (uint64_t)nf, (uint8_t)en);
}
static int64_t kont_call_horizon(int rec, int64_t p1, int64_t mg, int64_t ew, int64_t pl) {
    return (int64_t)g_fn_horizon((uint8_t)rec, (uint64_t)p1, (uint64_t)mg, (uint64_t)ew, (uint64_t)pl);
}
static int64_t kont_call_scratch(int64_t cw, int64_t na, int64_t pc,
                                 int64_t ng, int64_t rb, int64_t bb) {
    return (int64_t)g_fn_scratch((uint64_t)cw, (uint64_t)na, (uint64_t)pc,
                                 (uint64_t)ng, (uint64_t)rb, (uint64_t)bb);
}
static int64_t kont_call_ewma(int64_t c, int64_t o, int64_t a) {
    return (int64_t)g_fn_ewma((uint64_t)c, (uint64_t)o, (uint64_t)a);
}
static int64_t kont_call_regime(int64_t ew, int64_t lo, int64_t hi) {
    return (int64_t)g_fn_regime((uint64_t)ew, (uint64_t)lo, (uint64_t)hi);
}
END-C
)
  (define %oracle-load! (c-lambda (UTF-8-string UTF-8-string) int "kont_oracle_load"))
  (define %lean-resync-action (c-lambda (int int int int64 int64 int64) int64 "kont_call_resync"))
  (define %lean-adaptive-root-width (c-lambda (int64 int64 int64 int64 int64 int64 int64 int) int64 "kont_call_root_w"))
  (define %lean-neural-horizon-depth (c-lambda (int int64 int64 int64 int64) int64 "kont_call_horizon"))
  (define %lean-adaptive-scratch-width (c-lambda (int64 int64 int64 int64 int64 int64) int64 "kont_call_scratch"))
  (define %lean-ewma-update-bps (c-lambda (int64 int64 int64) int64 "kont_call_ewma"))
  (define %lean-calibrator-regime (c-lambda (int64 int64 int64) int64 "kont_call_regime")))

(def (%lcg-next (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def (%encode-resync-sym sym) => :fixnum
  (case sym
    ((noop)            0)
    ((sync-prefill)    1)
    ((rollback-prefix) 2)
    ((purge-reset)     3)
    (else             -1)))

(def (%encode-regime-sym sym) => :fixnum
  (case sym
    ((fanout-guard)      0)
    ((balanced-adaptive) 1)
    ((aggressive-deep)   2)
    (else               -1)))

(def (%resolve-oracle-dylib root) => :string
  (let ((cands (list (string-append root "/dev/proofs/lean/.lake/build/lib/libKontinuumProofs_DomainEquivalenceOracle.dylib")
                     (string-append root "/dev/proofs/lean/.lake/build/lib/libKontinuumProofs_DomainEquivalenceOracle.so")
                     (string-append root "/dev/proofs/lean/.lake/build/lib/libDomainEquivalenceOracle.dylib")
                     (string-append root "/dev/proofs/lean/.lake/build/lib/libDomainEquivalenceOracle.so"))))
    (:- (let lp ((xs cands))
          (cond
           ((null? xs) (car cands))
           ((file-exists? (car xs)) (car xs))
           (else (lp (cdr xs)))))
        :string)))

(def (%resolve-leanpoo-dylib root) => :string
  (let ((cands (list (string-append root "/dev/proofs/lean/.lake/packages/LeanPoo/.lake/build/lib/libLeanPoo_LeanPoo.dylib")
                     (string-append root "/dev/proofs/lean/.lake/packages/LeanPoo/.lake/build/lib/libLeanPoo_LeanPoo.so")
                     (string-append root "/dev/proofs/lean/.lake/build/lib/libLeanPoo_LeanPoo.dylib")
                     (string-append root "/dev/proofs/lean/.lake/build/lib/libLeanPoo_LeanPoo.so"))))
    (:- (let lp ((xs cands))
          (cond
           ((null? xs) "")
           ((file-exists? (car xs)) (car xs))
           (else (lp (cdr xs)))))
        :string)))

(def (verify-all-lean-scheme-equivalences! (root : :string := ".") (samples : :fixnum := 10000)) => :fixnum
  (let ((lp-dylib (%resolve-leanpoo-dylib root))
        (dylib    (%resolve-oracle-dylib root)))
    (unless (fx= (%oracle-load! lp-dylib dylib) 1)
      (error "Failed to load native Lean DomainEquivalenceOracle dylib" dylib))
    (let* ((s 1337)
           (mismatches 0)
           (total 0)
           (next-r! (lambda (mod)
                      (set! s (%lcg-next s))
                      (fxmodulo s mod))))
      (let lp ((i 0))
        (when (fx< i samples)
          ;; 1. `classifyResyncAction` <-> `mc.mcone-neural-spine-sync-action`
          (let* ((so? (fx= (next-r! 2) 1))
                 (es? (fx= (next-r! 2) 1))
                 (cg? (fx= (next-r! 2) 1))
                 (db  (next-r! 256))
                 (da  (if (fx= (next-r! 4) 0) db (fx+ db (next-r! 256))))
                 (tp  (if (fx= (next-r! 5) 0) da (next-r! 512)))
                 (scm (%encode-resync-sym (mc.mcone-neural-spine-sync-action so? es? cg? db da tp)))
                 (ln  (%lean-resync-action (if so? 1 0) (if es? 1 0) (if cg? 1 0) db da tp)))
            (set! total (fx+ total 1))
            (unless (= scm ln)
              (set! mismatches (fx+ mismatches 1))
              (error "Lean/Scheme drift in resync-action" (list so? es? cg? db da tp scm ln))))

          ;; 2. `adaptiveRootWidth` <-> `mc.mcone-adaptive-root-width`
          (let* ((dr  (fx+ 1 (next-r! 12)))
                 (mr  (next-r! 6))
                 (sc  (fx+ 4 (next-r! 29)))
                 (pd  (fx+ 1 (next-r! 20)))
                 (mg  (next-r! 10001))
                 (cm  (next-r! 10001))
                 (nf  (next-r! 6))
                 (en? (fx= (next-r! 2) 1))
                 (scm (mc.mcone-adaptive-root-width dr mr sc pd mg cm nf en?))
                 (ln  (%lean-adaptive-root-width dr mr sc pd mg cm nf (if en? 1 0))))
            (set! total (fx+ total 1))
            (unless (= scm ln)
              (set! mismatches (fx+ mismatches 1))
              (error "Lean/Scheme drift in adaptive-root-width" (list dr mr sc pd mg cm nf en? scm ln))))

          ;; 3. `neuralHorizonDepth` <-> `mc.mcone-neural-spine-horizon-budget`
          (let* ((rec? (fx= (next-r! 2) 1))
                 (p1   (next-r! 10001))
                 (mg   (next-r! 10001))
                 (ew   (next-r! 10001))
                 (pl   (next-r! 20))
                 (scm  (mc.mcone-neural-spine-horizon-budget rec? p1 mg ew pl))
                 (ln   (%lean-neural-horizon-depth (if rec? 1 0) p1 mg ew pl)))
            (set! total (fx+ total 1))
            (unless (= scm ln)
              (set! mismatches (fx+ mismatches 1))
              (error "Lean/Scheme drift in neural-horizon-depth" (list rec? p1 mg ew pl scm ln))))

          ;; 4. `adaptiveScratchWidth` <-> `wf.recur-replay-adaptive-scratch-width`
          (let* ((cw  (next-r! 33))
                 (na  (next-r! 33))
                 (pc  (next-r! 65))
                 (ng  (next-r! 40))
                 (rb  (fx* 256 (next-r! 64)))
                 (bb  (fx* 65536 (next-r! 128)))
                 (scm (wf.recur-replay-adaptive-scratch-width cw na pc ng rb bb))
                 (ln  (%lean-adaptive-scratch-width cw na pc ng rb bb)))
            (set! total (fx+ total 1))
            (unless (= scm ln)
              (set! mismatches (fx+ mismatches 1))
              (error "Lean/Scheme drift in adaptive-scratch-width" (list cw na pc ng rb bb scm ln))))

          ;; 5. `ewmaUpdateBps` <-> `mc.mcone-ewma-update-bps`
          (let* ((cb  (next-r! 12000))
                 (ob  (next-r! 12000))
                 (ab  (next-r! 10000))
                 (scm (mc.mcone-ewma-update-bps cb ob ab))
                 (ln  (%lean-ewma-update-bps cb ob ab)))
            (set! total (fx+ total 1))
            (unless (= scm ln)
              (set! mismatches (fx+ mismatches 1))
              (error "Lean/Scheme drift in ewma-update-bps" (list cb ob ab scm ln))))

          ;; 6. `calibratorRegime` <-> `mc.mcone-calibrator-regime`
          (let* ((ew  (next-r! 10001))
                 (lo  (next-r! 9999))
                 (hi  (fx+ lo (fx+ 1 (next-r! (fx- 10000 lo)))))
                 (pol (.cc mc.MconeCalibratorPolicy. low-accept-bps: lo high-accept-bps: hi init-accept-bps: ew))
                 (cal (mc.new-mcone-calibrator-state policy: pol))
                 (scm (%encode-regime-sym (mc.mcone-calibrator-regime cal)))
                 (ln  (%lean-calibrator-regime ew lo hi)))
            (set! total (fx+ total 1))
            (unless (= scm ln)
              (set! mismatches (fx+ mismatches 1))
              (error "Lean/Scheme drift in calibrator-regime" (list ew lo hi scm ln))))

          (lp (fx+ i 1))))
      (displayln "LEAN_SCHEME_C_ABI_DIFFERENTIAL_EQUIVALENCE_OK laws=6 samples_per_law=" samples
                 " total_checks=" total " mismatches=" mismatches)
      total)))

(def (main . args)
  (let ((root (if (pair? args) (car args) ".")))
    (verify-all-lean-scheme-equivalences! root 10000)))
