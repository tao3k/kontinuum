;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 21 Live Apple M2 Pro 2-OS-Process End-to-End Verification
;;; (`t/yanxu/Server/idwr-nested-triplane-test.ss`):
;;;   1. `REQ-IDWR-18` 32 GB Apple Silicon Metal Working-Set Residency Gate
;;;      (25,559 MiB working set: proves OpenJev-4B + Gemma-4-26B co-resident admitted;
;;;       OpenJev-4B + Qwen4-35B-IQ4 full-resident rejected -> cold-strata/remote-RPC).
;;;   2. Real 2-OS-Process Distributed TCP `fast-rpc` (`OP_IDWR_DECIDE`) Mesh:
;;;      Coordinator process loads 0 MB local GPU weights and talks over TCP `127.0.0.1:19425`
;;;      to an isolated OS child process (`idwr-gpu-worker-proc.ss`) hosting `OpenJev-4B MXFP4`.
;;;   3. Depth-2 Cross-Layer Spec-Code Co-Evolution (`run-nested-spec-code-coevo!`):
;;;      Layer 1 (`safe_math.h` + `contract.sysml`) -> Layer 2 (`safe_math.c`) ->
;;;      exhausts Layer 2 under unsatisfiable spec -> CROSS-LAYER BACKTRACK unwinding Savepoints
;;;      (depth 2 -> 1 -> 0) -> switches to satisfiable spec -> CDCL skips doomed underflow impl ->
;;;      parallel `clang + cbmc --z3 + sysml -strict` proves final co-evolved pair -> atomic commit!

(import :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/actor-amb
        :tao3k/kontinuum/server/actor-protocol/idwr-formal-oracles
        :tao3k/kontinuum/server/actor-protocol/idwr-triplane-tx
        :tao3k/kontinuum/server/actor-protocol/idwr-nested-triplane)

(def (check! name cond-val)
  (unless cond-val
    (error "Phase 21 assertion failed" name)))

(def (%write-raw! path text)
  (let ((p (open-output-file path)))
    (display text p)
    (close-output-port p)))

(def +sysml-ok+
  "package CoEvoSpec {\n  private import ScalarValues::*;\n  calc def Audit { return ok : Boolean = (10 >= 4); }\n}\n")

(def +hdr-unsat+
  "#ifndef SAFE_MATH_H\n#define SAFE_MATH_H\n#include <stdint.h>\n#define POSTCOND(a, r) ((r) > (a))\nuint32_t safe_sub(uint32_t a, uint32_t b);\n#endif\n")

(def +hdr-sat+
  "#ifndef SAFE_MATH_H\n#define SAFE_MATH_H\n#include <stdint.h>\n#define POSTCOND(a, r) ((r) <= (a))\nuint32_t safe_sub(uint32_t a, uint32_t b);\n#endif\n")

(def +c-underflow+
  "#include \"safe_math.h\"\n#include <assert.h>\nuint32_t safe_sub(uint32_t a, uint32_t b) { return a - b; }\nint main(void) { uint32_t a = 2u, b = 5u; uint32_t r = safe_sub(a, b); assert(POSTCOND(a, r)); return 0; }\n")

(def +c-guarded+
  "#include \"safe_math.h\"\n#include <assert.h>\nuint32_t safe_sub(uint32_t a, uint32_t b) { return (a >= b) ? (a - b) : 0u; }\nint main(void) { uint32_t a = 2u, b = 5u; uint32_t r = safe_sub(a, b); assert(POSTCOND(a, r)); return 0; }\n")

(def (%wait-worker-ready port)
  (let lp ((n 0))
    (let ((line (read-line port)))
      (cond
        ((eof-object? line) (error "GPU worker exited before ready"))
        ((and (>= (string-length line) 16)
              (string=? (substring line 0 16) "GPU_WORKER_READY"))
         line)
        ((> n 200) (error "GPU worker ready timeout"))
        (else (lp (fx+ n 1)))))))

(def (run-phase21-tests! (gxi-bin : :string))
  ;; 1. Formal 32 GB Metal Working-Set Residency Gate (`REQ-IDWR-18`)
  (let* ((p-gemma (plan-mesh-residency '((openjev-4b-mxfp4 . 2300) (gemma4-26b-q4 . 14336))))
         (p-qwen-full (plan-mesh-residency '((openjev-4b-mxfp4 . 2300) (qwen4-35b-iq4 . 31744))
                                           remote-isolated?: #f))
         (p-qwen-strata (plan-mesh-residency '((openjev-4b-mxfp4 . 2300) (qwen4-35b-hot-strata . 16384)))))
    (check! 'gemma-co-resident-ok (cdr (assq 'admitted-co-resident? p-gemma)))
    (check! 'gemma-headroom-pos (> (cdr (assq 'headroom-mb p-gemma)) 8000))
    (check! 'qwen-full-rejected (not (cdr (assq 'admitted-co-resident? p-qwen-full))))
    (check! 'qwen-full-mode (eq? (cdr (assq 'mode p-qwen-full)) 'requires-cold-strata-or-remote-rpc))
    (check! 'qwen-strata-admitted (cdr (assq 'admitted-co-resident? p-qwen-strata)))
    (check! 'nested-sp-leak-blocked (not (idwr-residency-nested-coevo-admitted? 25559 5120 16764 2 2 2 3 1)))
    (displayln "P21_RESIDENCY_32GB_OK: gemma_active=" (cdr (assq 'active-resident-mb p-gemma))
               "MiB(+headroom=" (cdr (assq 'headroom-mb p-gemma)) "MiB)"
               " qwen35b_full=" (cdr (assq 'active-resident-mb p-qwen-full)) "MiB->REJECTED"
               " qwen35b_strata=" (cdr (assq 'active-resident-mb p-qwen-strata)) "MiB->ADMITTED"))

  ;; 2. Spawn SEPARATE OS Child Process hosting OpenJev-4B MXFP4 Metal GPU TCP fast-rpc Server!
  (let* ((tcp-port 19425)
         (stop-file "/tmp/kont_p21_worker.stop")
         (ws-root "/tmp/kont_p21_coevo_repo")
         (jpath "/tmp/kont_p21_coevo_memtree.journal"))
    (when (file-exists? stop-file) (delete-file stop-file))
    (when (file-exists? jpath) (delete-file jpath))
    (unless (file-exists? ws-root) (create-directory ws-root))
    (%write-raw! (string-append ws-root "/safe_math.h") "/* baseline header */\n")
    (%write-raw! (string-append ws-root "/safe_math.c") "/* baseline impl */\n")
    (%write-raw! (string-append ws-root "/contract.sysml") "/* baseline spec */\n")
    (let* ((worker (open-process
                     (list path: gxi-bin
                           arguments: (list "-:p2" "t/yanxu/Server/idwr-gpu-worker-proc.ss"
                                            (number->string tcp-port) stop-file)
                           stdin-redirection: #f
                           stdout-redirection: #t
                           stderr-redirection: #t)))
           (ready-line (%wait-worker-ready worker)))
      (displayln "P21_SEPARATE_OS_GPU_PROC_OK: " ready-line)
      (try
        ;; 3. Run Depth-2 Cross-Layer Spec-Code Co-Evolution (Coordinator has 0 MB local GPU weights!)
        (let* ((remote-eval (make-remote-fastrpc-evaluator-engine
                              'cross-proc-gpu-eval tcp-port actor-name: "idwr-gpu-worker-proc"))
               (verifiers
                 (list (make-workspace-clang-oracle 'ws-clang ws-root "safe_math.c")
                       (make-workspace-cbmc-oracle  'ws-cbmc  ws-root "safe_math.c")
                       (make-workspace-sysml-oracle 'ws-sysml ws-root "contract.sysml" "CoEvoSpec::Audit()")))
               ;; Two unsatisfiable specs in slots 0 & 1 ensure whichever slot {0,1} the remote GPU
               ;; picks first triggers full cross-layer backtracking across Savepoint depth 2 -> 1 -> 0!
               (spec-cands
                 (list
                   `((id . spec-unsat-0)
                     (files . (("safe_math.h" . ,+hdr-unsat+)
                               ("contract.sysml" . ,+sysml-ok+))))
                   `((id . spec-unsat-1)
                     (files . (("safe_math.h" . ,+hdr-unsat+)
                               ("contract.sysml" . ,+sysml-ok+))))
                   `((id . spec-sat)
                     (files . (("safe_math.h" . ,+hdr-sat+)
                               ("contract.sysml" . ,+sysml-ok+))))))
               (impl-cands-fn
                 (lambda (_spec)
                   (list
                     `((id . impl-underflow-0)
                       (tags . (underflow-pattern cbmc-overflow))
                       (files . (("safe_math.c" . ,+c-underflow+))))
                     `((id . impl-underflow-1)
                       (tags . (underflow-pattern cbmc-overflow))
                       (files . (("safe_math.c" . ,+c-underflow+))))
                     `((id . impl-guarded)
                       (tags . (guarded-safe))
                       (files . (("safe_math.c" . ,+c-guarded+)))))))
               (res (run-nested-spec-code-coevo!
                      ws-root 42 (s32vector 77)
                      spec-cands impl-cands-fn remote-eval verifiers
                      metal-working-set-mb: 25559 active-resident-mb: 2428 remote-rpc-isolated?: #t)))
          (check! 'coevo-verified (cdr (assq 'verified? res)))
          (check! 'coevo-win-spec (eq? (cdr (assq 'winning-spec-id res)) 'spec-sat))
          (check! 'coevo-win-impl (eq? (cdr (assq 'winning-impl-id res)) 'impl-guarded))
          (check! 'coevo-cross-layer-bt (>= (cdr (assq 'cross-layer-backtracks res)) 2))
          (check! 'coevo-cdcl-skip (>= (cdr (assq 'cdcl-skipped res)) 1))
          (check! 'coevo-final-depth0 (fx= (cdr (assq 'final-depth res)) 0))
          (check! 'coevo-all-3-oracles
                  (equal? (cdr (assq 'verifier-notes res))
                          '(clang-ws-clean cbmc-ws-proven sysml-ws-valid)))
          (check! 'coevo-disk-hdr-sat
                  (equal? (tx-file-fnv64 (string-append ws-root "/safe_math.h"))
                          (tx-string-fnv64 +hdr-sat+)))
          (check! 'coevo-disk-c-guarded
                  (equal? (tx-file-fnv64 (string-append ws-root "/safe_math.c"))
                          (tx-string-fnv64 +c-guarded+)))
          (displayln "P21_NESTED_COEVO_OK: win=(" (cdr (assq 'winning-spec-id res)) "," (cdr (assq 'winning-impl-id res)) ")"
                     " spec_att=" (cdr (assq 'spec-attempts res))
                     " impl_att=" (cdr (assq 'impl-attempts res))
                     " inner_rb=" (cdr (assq 'inner-rollbacks res))
                     " cross_layer_bt=" (cdr (assq 'cross-layer-backtracks res))
                     " cdcl_skip=" (cdr (assq 'cdcl-skipped res))
                     " req18_checks=" (cdr (assq 'req18-checks res)))

          ;; 4. Self-Learning Closure (`REQ-IDWR-16`): consolidate proven co-evolved episode into MemTree journal!
          (check! 'init-journal
                  (memtree-journal-save!
                    jpath (u32vector 0 42) '() '() '()
                    (s32vector 9001 9002)
                    (u32vector 0 0 1 1 0 2  1 100 0 0 2 2)
                    (s32vector 500 501 510 511) 2))
          (let ((c-res (memtree-journal-consolidate-episode!
                         jpath
                         `((verified? . #t)
                           (verifier-notes . ((ws-clang . clang-ws-clean)
                                              (ws-cbmc . cbmc-ws-proven)
                                              (ws-sysml . sysml-ws-valid))))
                         42 42 888 (s32vector 888 889))))
            (check! 'coevo-consolidated (cdr (assq 'consolidated? c-res)))
            (check! 'coevo-n-oracles (fx= (cdr (assq 'n-oracles c-res)) 3))
            (displayln "P21_MEMTREE_CONSOLIDATE_OK: leaf=888 n_oracles=" (cdr (assq 'n-oracles c-res))
                       " num_nodes=" (cdr (assq 'num-nodes c-res)))))
        (finally
          (%write-raw! stop-file "stop\n")
          (let ((st (process-status worker)))
            (close-port worker)
            (when (file-exists? stop-file) (delete-file stop-file))
            (when (file-exists? jpath) (delete-file jpath))
            (check! 'worker-clean-exit (fx= st 0))
            (displayln "P21_GPU_WORKER_CLEAN_EXIT_OK: status=" st))))))
  (displayln "HARNESS-OK"))

(let* ((args (command-line))
       (gxi (if (> (length args) 2) (caddr args) (car args))))
  (run-phase21-tests! gxi))
