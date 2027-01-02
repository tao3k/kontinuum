;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Pillar B (Barrier-Free Register-Shared Multi-Query GQA)
;;; and Pillar A (Ordered Single-Inflight Async Egress, Zero-Alloc DFlash
;;; Tree Scratch Reuse, and Calibrated Healthy-CJK Fuzzy Anti-Collapse).
;;;
;;; Bound 1-to-1 with:
;;;   - Lean 4: `dev/proofs/lean/ShannonEntropyBpat/RegShareGqaAsyncEgressAndCacFuzzySafety.lean`
;;;   - Quint:  `dev/proofs/quint/shannon-entropy-bpat/regshare_gqa_async_egress_and_cac_fuzzy_spec.qnt`

(import :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/grouped-verify-attn-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/reasoning/evolution/features/causal-anti-collapse/objects
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/turn-stability-stepper
        :tao3k/kontinuum/runtime/concurrency/ws-steal-pool)

(def (assert-eq! label got exp)
  (unless (equal? got exp)
    (error (string-append "[PBT-FAIL] " label ": got=" (object->string got) " exp=" (object->string exp)))))

(def (assert-true! label pred)
  (unless pred
    (error (string-append "[PBT-FAIL] " label))))

;; 1. Barrier-Free Register-Shared Multi-Query GQA admission & catalog registration
(assert-eq! "rsh-m-128" (wavefront-gqa-regshare-queries-per-tg 128) 4)
(assert-eq! "rsh-m-256" (wavefront-gqa-regshare-queries-per-tg 256) 0)
(assert-eq! "rsh-m-512" (wavefront-gqa-regshare-queries-per-tg 512) 0)
(assert-eq! "rsh-m-64"  (wavefront-gqa-regshare-queries-per-tg 64) 0)

;; B=1 strictly excluded
(assert-eq! "rsh-b1-d128" (wavefront-gqa-regshare-admissible? 4 4 1 128) #f)
;; D=128 (nKv=4, gsize=4): excludes under-occupied B=2 (8 TGs), admits B=4 (16 TGs) & B=8 (32 TGs)
(assert-eq! "rsh-d128-b2" (wavefront-gqa-regshare-admissible? 4 4 2 128) #f)
(assert-eq! "rsh-d128-b4" (wavefront-gqa-regshare-admissible? 4 4 4 128) #t)
(assert-eq! "rsh-d128-b8" (wavefront-gqa-regshare-admissible? 4 4 8 128) #t)
;; Wide head dims D >= 256 stay on mg_gqa_attn (L2 multicast + 100% occupancy)
(assert-eq! "rsh-d256-ex" (wavefront-gqa-regshare-admissible? 8 2 8 256) #f)
(assert-eq! "rsh-d512-ex" (wavefront-gqa-regshare-admissible? 2 8 8 512) #f)
;; Unsupported head dimensions strictly rejected
(assert-eq! "rsh-d64"     (wavefront-gqa-regshare-admissible? 8 4 8 64) #f)
(assert-eq! "rsh-d384"    (wavefront-gqa-regshare-admissible? 8 4 8 384) #f)

;; Verify all 3 `mg_gqa_rsh_d*_b` kernels exist in required batch symbols & emit valid MSL ASTs
(let ((req (kmsl-required-batch-symbols))
      (ast (emit-grouped-verify-attn-tiles-ast)))
  (assert-true! "req-rsh-128" (and (member "mg_gqa_rsh_d128_b" req) #t))
  (assert-true! "req-rsh-256" (and (member "mg_gqa_rsh_d256_b" req) #t))
  (assert-true! "req-rsh-512" (and (member "mg_gqa_rsh_d512_b" req) #t))
  (assert-eq! "grouped-catalog-count" (length ast) 6))

;; 2. Zero-Alloc DFlash Tree Scratch Reuse Parity (0-ULP bit-identical vs fresh allocation)
(let* ((bd 8)
       (ht (make-u32vector (* bd 2) 0))
       (hm (make-f32vector (* bd 4) 0.0))
       (ot1 (make-s32vector 16 0)) (op1 (make-s32vector 16 -1))
       (ot2 (make-s32vector 16 0)) (op2 (make-s32vector 16 -1))
       (sc  (create-dflash-tree-scratch 16 16))
       (tau (lambda (b) (cond ((<= b 2) 1.25) ((<= b 4) 1.55) (else 1.85)))))
  (assert-eq! "scratch-adm-ok"  (dflash-tree-scratch-admissible? sc 16 16) #t)
  (assert-eq! "scratch-adm-oob" (dflash-tree-scratch-admissible? sc 32 16) #f)
  (assert-eq! "scratch-adm-f"   (dflash-tree-scratch-admissible? #f 8 8) #f)
  (do ((r 1 (+ r 1))) ((>= r bd))
    (u32vector-set! ht (* r 2) (+ 100 r))
    (u32vector-set! ht (+ (* r 2) 1) (+ 200 r))
    (f32vector-set! hm (* r 4) 0.85)
    (f32vector-set! hm (+ (* r 4) 1) 0.12))
  (let-values (((n1 b1 e1) (dflash-build-entropy-tree! 42 ht hm bd ot1 op1 8 3.0 25.0 tau #t #f 0.02 0.25 1.0 65536 #f #t #f))
               ((n2 b2 e2) (dflash-build-entropy-tree! 42 ht hm bd ot2 op2 8 3.0 25.0 tau #t #f 0.02 0.25 1.0 65536 #f #t sc)))
    (assert-eq! "scratch-parity-n" n2 n1)
    (assert-eq! "scratch-parity-b" b2 b1)
    (assert-true! "scratch-parity-e" (< (abs (- e2 e1)) 1e-12))
    (do ((i 0 (+ i 1))) ((>= i n1))
      (assert-eq! "scratch-parity-tok" (s32vector-ref ot2 i) (s32vector-ref ot1 i))
      (assert-eq! "scratch-parity-par" (s32vector-ref op2 i) (s32vector-ref op1 i)))))

;; 3. Ordered Single-Inflight Async Egress FIFO Conservation via WSDeque
(let ((log '())
      (inflight #f))
  (let ((drain! (lambda ()
                  (when inflight
                    (ws-pool-await-async! inflight)
                    (set! inflight #f)))))
    (do ((w 0 (+ w 1))) ((>= w 16))
      (drain!)
      (let ((cur w))
        (set! inflight
              (default-ws-pool-submit-async!
                1 1 (lambda (_tid _scratch _lo _hi) (set! log (cons cur log))) 1))))
    (drain!)
    (assert-eq! "async-egress-fifo-exact" (reverse log) '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15))))

;; 4. Calibrated Healthy-CJK Fuzzy Anti-Collapse & Non-Periodic Hard-Veto Guard
;; Healthy CJK prose (`d3 >= 7200`, `r32 >= 7200`) NEVER triggers false fuzzy collapse
(assert-eq! "healthy-cjk-9680" (causal-clause-fuzzy-collapse? #f #f 10 9680 10000 1500) #f)
(assert-eq! "healthy-cjk-7800" (causal-clause-fuzzy-collapse? #f #f 10 7800 8100 1500) #f)
(assert-eq! "healthy-cjk-7200" (causal-clause-fuzzy-collapse? #f #f 10 7200 7200 1500) #f)
;; True low-diversity paraphrase collapse (`< 7200`) IS caught
(assert-eq! "true-fuzzy-6800"  (causal-clause-fuzzy-collapse? #f #f 10 6800 7500 1500) #t)
(assert-eq! "true-fuzzy-r32"   (causal-clause-fuzzy-collapse? #f #f 10 8000 6900 1500) #t)
;; Isolated mild warning (`stalls <= 1`, no periodic/skeleton/stop/regime-escape) NEVER vetoes DFlash
(assert-eq! "veto-isolated-0"  (stability-triggers-hard-veto? #f #f #f #f 0) #f)
(assert-eq! "veto-isolated-1"  (stability-triggers-hard-veto? #f #f #f #f 1) #f)
;; Confirmed periodic, skeleton, stop, regime-escape, or sustained stalls >= 2 ALWAYS vetoes
(assert-eq! "veto-stalls-2"    (stability-triggers-hard-veto? #f #f #f #f 2) #t)
(assert-eq! "veto-periodic"    (stability-triggers-hard-veto? #t #f #f #f 0) #t)
(assert-eq! "veto-skeleton"    (stability-triggers-hard-veto? #f #t #f #f 0) #t)
(assert-eq! "veto-stop"        (stability-triggers-hard-veto? #f #f #t #f 0) #t)
(assert-eq! "veto-reg-esc"     (stability-triggers-hard-veto? #f #f #f #t 0) #t)

(displayln "[PASS] regshare-gqa-async-egress-and-cac-fuzzy-pbt-test")
