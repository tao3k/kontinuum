;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 20 Live Apple M2 Pro End-to-End Verification (`t/yanxu/Server/idwr-triplane-tx-test.ss`):
;;;   1. `REQ-IDWR-17` Tri-Plane Atomic Rewind C11 Contract Gate.
;;;   2. Single-mmap `PackStore` Tier-3 Park, Real 768-Head Content-Addressed Deduplication,
;;;      Zero-Syscall Recall (`restore-syscalls == 0`), Cross-Tenant Fail-Closed & DRed Compaction.
;;;   3. Universal Live Metal GPU Token Generation (`NativeModelProposerEngine.`).
;;;   4. Full Tri-Plane Transactional Multi-File Synthesis (`run-triplane-epistemic-tx!`):
;;;      Live GPU Proposer + Live Loopback TCP `fast-rpc` Evaluator + Parallel `clang -Wall -Werror`
;;;      + `cbmc --z3` + `sysml -strict` Oracles + `:gerbil-ascent` CDCL Backjump +
;;;      Zero-Syscall PackStore Rewind + Exact Multi-File Workspace Rollback/Commit.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/profiles/inference/openjev-compact
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-wire
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/ascent-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/actor-amb
        :tao3k/kontinuum/server/actor-protocol/idwr-formal-oracles
        :tao3k/kontinuum/server/actor-protocol/idwr-triplane-tx)

(def (check! name cond-val)
  (unless cond-val
    (error "Phase 20 assertion failed" name)))

(def (%resolve-openjev-paths)
  (let loop ((prefixes '("" "../../../")))
    (if (null? prefixes)
      (values #f #f)
      (let* ((p  (car prefixes))
             (g  (string-append p ".cache/models/openjev-4b/backbone-mxfp4.gguf"))
             (hd (string-append p ".cache/models/openjev-4b/decision_head.safetensors")))
        (if (and (file-exists? g) (file-exists? hd))
          (values g hd)
          (loop (cdr prefixes)))))))

(def (%now-ms)
  (* (time->seconds (current-time)) 1000.0))

(def (%write-raw! path text)
  (let ((p (open-output-file path)))
    (display text p)
    (close-output-port p)))

(def +sysml-valid-contract+
  "package SafeSubSpec {\n  private import ScalarValues::*;\n  calc def Audit { return ok : Boolean = (10 >= 4); }\n}\n")

(def +hdr-base+
  "#ifndef SAFE_MATH_H\n#define SAFE_MATH_H\n#include <stdint.h>\nuint32_t safe_sub(uint32_t a, uint32_t b);\n#endif\n")

(def +c-base+
  "#include \"safe_math.h\"\nuint32_t safe_sub(uint32_t a, uint32_t b) { return a >= b ? a - b : 0u; }\n")

(def +c-buggy-underflow+
  "#include \"safe_math.h\"\n#include <assert.h>\nuint32_t safe_sub(uint32_t a, uint32_t b) { return a - b; }\nint main(void) { uint32_t a = 2u, b = 5u; uint32_t r = safe_sub(a, b); assert(r <= a); return 0; }\n")

(def +c-clean-guarded+
  "#include \"safe_math.h\"\n#include <assert.h>\nuint32_t safe_sub(uint32_t a, uint32_t b) { return (a >= b) ? (a - b) : 0u; }\nint main(void) { uint32_t a = 2u, b = 5u; uint32_t r = safe_sub(a, b); assert(r <= a); return 0; }\n")

(def (run-phase20-tests!)
  ;; 1. REQ-IDWR-17 C11 Contract Gate
  (check! 'tx-rollback-ok   (idwr-triplane-tx-admitted? 0 0 0 1 0 3 3 1 2))
  (check! 'tx-commit-ok     (idwr-triplane-tx-admitted? 1 1 0 1 0 3 3 2 2))
  (check! 'tx-split-brain   (not (idwr-triplane-tx-admitted? 0 0 0 1 0 3 2 1 2)))
  (check! 'tx-retracted     (not (idwr-triplane-tx-admitted? 0 0 0 1 1 3 3 1 2)))
  (check! 'tx-nonzero-sys   (not (idwr-triplane-tx-admitted? 0 0 1 1 0 3 3 1 2)))
  (check! 'tx-unverified-cm (not (idwr-triplane-tx-admitted? 1 0 0 1 0 3 3 1 1)))
  (check! 'tx-cdcl-regress  (not (idwr-triplane-tx-admitted? 0 0 0 1 0 3 3 2 1)))
  (displayln "P20_CONTRACT_REQ_IDWR_17_OK")

  (let-values (((gguf head) (%resolve-openjev-paths)))
    (unless (and gguf head)
      (error "OpenJev-4B MXFP4 local weights not found"))
    (let* ((rt (idwr-emmu-rt-open gguf head backend: "metal" max-ssm-slots: 2 max-batch: 128 max-seq-len: 512))
           (p-scope (idwr-emmu-scope-open rt emmu-slot: 0 weaver-domain: 42 max-blocks: 64))
           (gh-p (make-u8vector 16 42))
           (gh-c (make-u8vector 16 77))
           (pack-path "/tmp/kont_p20_triplane.kpack")
           (cart-path "/tmp/kont_p20_baseline.kcart")
           (ws-root "/tmp/kont_p20_repo"))
      (when (file-exists? pack-path) (delete-file pack-path))
      (when (file-exists? cart-path) (delete-file cart-path))
      (check! 'parent-publish
              (idwr-emmu-scope-publish!
                p-scope (string->bytes "p20-triplane-root")
                (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)
                gh-p))
      (let* ((orig-len (idwr-emmu-scope-len p-scope))
             (orig-spine (idwr-emmu-scope-h-spine p-scope))
             (pack (idwr-packstore-open pack-path)))

        ;; 2. Live Single-mmap PackStore Park, Dedup, Zero-Syscall Recall vs .kcart, & DRed Compaction
        (let* ((t-cart-s0 (%now-ms))
               (_ (check! 'cart-park (idwr-emmu-scope-park-cartridge! p-scope cart-path verify-and-escape?: #t)))
               (t-cart-r0 (%now-ms))
               (_ (check! 'cart-recall (idwr-emmu-scope-recall-cartridge! p-scope 42 cart-path)))
               (cart-recall-ms (- (%now-ms) t-cart-r0))
               (t-pk-p0 (%now-ms))
               (st-put1 (idwr-emmu-scope-park-pack! p-scope pack verify-and-escape?: #t))
               (pk-put-ms (- (%now-ms) t-pk-p0))
               (t-pk-r0 (%now-ms))
               (st-rec1 (idwr-emmu-scope-recall-pack! p-scope pack 42))
               (pk-recall-ms (- (%now-ms) t-pk-r0)))
          (check! 'pack-put1-ok (pair? st-put1))
          (check! 'pack-rec1-ok (pair? st-rec1))
          (check! 'pack-zero-syscalls (fx= (cdr (assq 'restore-syscalls st-rec1)) 0))
          ;; Cross-tenant PackStore recall must fail closed!
          (check! 'pack-xtenant-blocked (not (idwr-emmu-scope-recall-pack! p-scope pack 999)))
          ;; Publish an equivalent tenant-42 scope with distinct h_spine into the SAME PackStore
          ;; to verify real 768-head tenant-scoped content-addressed blob deduplication!
          (let* ((sib (idwr-emmu-scope-open rt emmu-slot: 2 weaver-domain: 42 max-blocks: 64))
                 (_ (check! 'sib-publish
                            (idwr-emmu-scope-publish!
                              sib (string->bytes "p20-triplane-sib-dedup")
                              (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)
                              gh-c)))
                 (st-put2 (idwr-emmu-scope-park-pack! sib pack verify-and-escape?: #t))
                 (dedup-hits (cdr (assq 'dedup-hits st-put2)))
                 (dedup-bytes (cdr (assq 'dedup-saved-bytes st-put2)))
                 (st-comp (idwr-emmu-scope-pack-retract-compact! sib pack 42)))
            (check! 'pack-put2-ok (pair? st-put2))
            (check! 'pack-dedup-positive (> dedup-hits 0))
            (check! 'pack-comp-ok (pair? st-comp))
            (check! 'pack-comp-gen2 (fx= (cdr (assq 'generation st-comp)) 2))
            (check! 'pack-comp-zero-ret (fx= (cdr (assq 'retracted-entries st-comp)) 0))
            ;; Post-DRed retracted sibling MUST fail closed on recall!
            (check! 'pack-post-dred-blocked (not (idwr-emmu-scope-recall-pack! sib pack 42)))
            (idwr-emmu-scope-close! sib)
            ;; Parent remains recallable with 0 syscalls after generational compaction!
            (check! 'pack-parent-repark (idwr-emmu-scope-repark-symbolic! p-scope nvme-block-id: 1))
            (let ((st-rec2 (idwr-emmu-scope-recall-pack! p-scope pack 42)))
              (check! 'pack-parent-survives-compaction (and (pair? st-rec2) (fx= (cdr (assq 'restore-syscalls st-rec2)) 0))))
            (displayln "P20_PACKSTORE_OK: cart_recall_ms=" (inexact->exact (round (* cart-recall-ms 10.0))) "/10"
                       " pack_recall_ms=" (inexact->exact (round (* pk-recall-ms 10.0))) "/10"
                       " pack_put_ms=" (inexact->exact (round (* pk-put-ms 10.0))) "/10"
                       " syscalls=" (cdr (assq 'restore-syscalls st-rec1))
                       " dedup_hits=" dedup-hits
                       " dedup_saved_kb=" (quotient dedup-bytes 1024)
                       " comp_gen=" (cdr (assq 'generation st-comp)))))

        ;; 3. Live Universal Metal GPU Token Generation (Parent Scope Bit-Intact!)
        (let ((gen (idwr-emmu-scope-generate-tokens! p-scope 42 (s32vector 101 202 303) max-new-tokens: 6)))
          (check! 'gpu-gen-ok (and gen (fx= (s32vector-length gen) 6)))
          (check! 'gpu-gen-nonzero
                  (or (> (s32vector-ref gen 0) 0) (> (s32vector-ref gen 1) 0) (> (s32vector-ref gen 2) 0)))
          (check! 'gpu-parent-len-intact (fx= (idwr-emmu-scope-len p-scope) orig-len))
          (check! 'gpu-parent-spine-intact (equal? (idwr-emmu-scope-h-spine p-scope) orig-spine))
          (displayln "P20_NATIVE_GPU_GEN_OK: n=" (s32vector-length gen)
                     " toks=" (list (s32vector-ref gen 0) (s32vector-ref gen 1) (s32vector-ref gen 2)
                                    (s32vector-ref gen 3) (s32vector-ref gen 4) (s32vector-ref gen 5))))

        ;; 4. Full End-to-End Tri-Plane Transactional Multi-File Synthesis
        (unless (file-exists? ws-root) (create-directory ws-root))
        (%write-raw! (string-append ws-root "/safe_math.h") +hdr-base+)
        (%write-raw! (string-append ws-root "/safe_math.c") +c-base+)
        (%write-raw! (string-append ws-root "/contract.sysml") +sysml-valid-contract+)
        (let* ((base-h-dig (tx-file-fnv64 (string-append ws-root "/safe_math.h")))
               (base-c-dig (tx-file-fnv64 (string-append ws-root "/safe_math.c")))
               (base-s-dig (tx-file-fnv64 (string-append ws-root "/contract.sysml")))
               ;; Spawn live loopback TCP fast-rpc evaluator server backed by live OpenJev-4B Metal GPU scope
               (tcp-port 19422)
               (bridge
                 (spawn-idwr-tcp-bridge!
                   tcp-port
                   (lambda (dec)
                     (let ((seq (cdr (assq 'seqno dec))))
                       (let-values (((ok? op om _st)
                                     (idwr-emmu-scope-decide!
                                       p-scope 42 (s32vector 77)
                                       (s32vector 11 12 13 14) (u32vector 2 2) 2)))
                         (unless ok? (error "remote tcp decide failed"))
                         (let ((slot (u32vector-ref om 0))
                               (conf-m (inexact->exact (round (* (f32vector-ref op 20) 1000.0)))))
                           (encode-fast-rpc-idwr-decide
                             "idwr-remote-eval" 42 77 2 slot conf-m 0 seq +frpc-flag-reply+)))))))
               (proposer
                 (make-native-gpu-proposer-engine
                   'openjev-gpu-proposer
                   OpenJev4bDecisionProfile.
                   (s32vector 101 202 303)
                   (lambda (gen-toks _ctx)
                     ;; Construct 3 coordinated multi-file patches anchored by live GPU tokens
                     (let ((t0 (s32vector-ref gen-toks 0)))
                       (list
                         `((tokens . ,(s32vector 501 (modulo (abs t0) 1000)))
                           (tags   . (patch-a cbmc-overflow))
                           (files  . (("safe_math.h" . ,+hdr-base+)
                                      ("safe_math.c" . ,+c-buggy-underflow+)
                                      ("contract.sysml" . ,+sysml-valid-contract+))))
                         `((tokens . ,(s32vector 502 (modulo (abs t0) 1000)))
                           (tags   . (patch-b cbmc-overflow))
                           (files  . (("safe_math.h" . ,+hdr-base+)
                                      ("safe_math.c" . ,+c-buggy-underflow+)
                                      ("contract.sysml" . ,+sysml-valid-contract+))))
                         `((tokens . ,(s32vector 503 (modulo (abs t0) 1000)))
                           (tags   . (patch-c guarded-safe))
                           (files  . (("safe_math.h" . ,+hdr-base+)
                                      ("safe_math.c" . ,+c-clean-guarded+)
                                      ("contract.sysml" . ,+sysml-valid-contract+)))))))
                   max-new-tokens: 4))
               (remote-eval (make-remote-fastrpc-evaluator-engine 'tcp-fastrpc-eval tcp-port))
               (verifiers
                 (list (make-workspace-clang-oracle 'ws-clang ws-root "safe_math.c")
                       (make-workspace-cbmc-oracle  'ws-cbmc  ws-root "safe_math.c")
                       (make-workspace-sysml-oracle 'ws-sysml ws-root "contract.sysml" "SafeSubSpec::Audit()")))
               (pack2-path "/tmp/kont_p20_tx_loop.kpack"))
          (when (file-exists? pack2-path) (delete-file pack2-path))
          (let* ((pack2 (idwr-packstore-open pack2-path))
                 (tx-res (run-triplane-epistemic-tx!
                           p-scope pack2 42 1 ws-root (s32vector 77)
                           (list proposer) remote-eval verifiers
                           max-backtracks: 3)))
            (check! 'tx-verified (cdr (assq 'verified? tx-res)))
            (check! 'tx-win2 (fx= (cdr (assq 'winning-index tx-res)) 2))
            (check! 'tx-att2 (fx= (cdr (assq 'attempts tx-res)) 2))
            (check! 'tx-bt1  (fx= (cdr (assq 'backtracks tx-res)) 1))
            (check! 'tx-cdcl-skip1 (fx= (cdr (assq 'cdcl-skipped tx-res)) 1))
            (check! 'tx-req17-checks (fx= (cdr (assq 'tx-checks-passed tx-res)) 2))
            (check! 'tx-notes-all-ok
                    (equal? (cdr (assq 'verifier-notes tx-res))
                            '(clang-ws-clean cbmc-ws-proven sysml-ws-valid)))
            (check! 'tx-learned-overflow
                    (memq 'cbmc-overflow (cdr (assq 'learned-tags tx-res))))
            (check! 'tx-pack-zero-syscalls
                    (fx= (cdr (assq 'restore-syscalls (cdr (assq 'pack-recall-stats tx-res)))) 0))
            (check! 'tx-disk-committed-clean
                    (equal? (tx-file-fnv64 (string-append ws-root "/safe_math.c"))
                            (tx-string-fnv64 +c-clean-guarded+)))
            (idwr-emmu-scope-close! (cdr (assq 'winning-scope tx-res)))
            (displayln "P20_TRIPLANE_TX_OK: win=" (cdr (assq 'winning-index tx-res))
                       " att=" (cdr (assq 'attempts tx-res))
                       " bt=" (cdr (assq 'backtracks tx-res))
                       " skip=" (cdr (assq 'cdcl-skipped tx-res))
                       " notes=" (cdr (assq 'verifier-notes tx-res))
                       " learned=" (cdr (assq 'learned-tags tx-res))
                       " req17_checks=" (cdr (assq 'tx-checks-passed tx-res)))

            ;; 5. Forced All-Fail Transaction -> Exact 3-File Bit-Identical Rollback Verification
            (%write-raw! (string-append ws-root "/safe_math.c") +c-base+)
            (let* ((pack3-path "/tmp/kont_p20_tx_fail.kpack")
                   (_ (when (file-exists? pack3-path) (delete-file pack3-path)))
                   (pack3 (idwr-packstore-open pack3-path))
                   (fail-prop
                     (make-native-gpu-proposer-engine
                       'fail-gpu-prop OpenJev4bDecisionProfile. (s32vector 101 202)
                       (lambda (_toks _ctx)
                         (list
                           `((tokens . ,(s32vector 601)) (tags . (bad-a))
                             (files . (("safe_math.h" . "CORRUPT_HDR\n")
                                       ("safe_math.c" . ,+c-buggy-underflow+)
                                       ("contract.sysml" . "BROKEN_SYSML\n"))))
                           `((tokens . ,(s32vector 602)) (tags . (bad-b))
                             (files . (("safe_math.h" . "CORRUPT_HDR_2\n")
                                       ("safe_math.c" . ,+c-buggy-underflow+)
                                       ("contract.sysml" . "BROKEN_SYSML_2\n"))))))
                       max-new-tokens: 2))
                   (fail-res (run-triplane-epistemic-tx!
                               p-scope pack3 42 1 ws-root (s32vector 77)
                               (list fail-prop) remote-eval verifiers max-backtracks: 2)))
              (idwr-packstore-close! pack3)
              (check! 'fail-tx-not-verified (not (cdr (assq 'verified? fail-res))))
              (check! 'fail-tx-hdr-restored (equal? (tx-file-fnv64 (string-append ws-root "/safe_math.h")) base-h-dig))
              (check! 'fail-tx-c-restored   (equal? (tx-file-fnv64 (string-append ws-root "/safe_math.c")) base-c-dig))
              (check! 'fail-tx-sys-restored (equal? (tx-file-fnv64 (string-append ws-root "/contract.sysml")) base-s-dig))
              (displayln "P20_ALL_FAIL_ROLLBACK_EXACT_OK: 3/3 files bit-identical"))

            (idwr-packstore-close! pack2))
          (stop-idwr-tcp-bridge! bridge))

        (idwr-packstore-close! pack))
      (idwr-emmu-scope-close! p-scope)
      (idwr-emmu-rt-close! rt)))
  (displayln "HARNESS-OK"))

(run-phase20-tests!)
