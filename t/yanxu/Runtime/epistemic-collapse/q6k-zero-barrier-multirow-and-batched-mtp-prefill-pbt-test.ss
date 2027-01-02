;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT Suite: Zero-Barrier Magic-Bias Q6_K Multi-Row LM-Head & Linear
;;; Tiles, Single-CB Batched Zero-Hole MTP Prompt KV Sync, Inductive MTP KV
;;; Alignment, and Over-RAM Silence-Warm B=2 Native MTP Admission.
;;; Bound 1-to-1 to `Q6kZeroBarrierMultiRowAndBatchedMtpPrefillSafety.lean`
;;; and `q6k_zero_barrier_multirow_and_batched_mtp_prefill_spec.qnt`.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-schedule/tile-descriptor-catalog
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/models/mtl-graph/compiler
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver)

(export q6k-zero-barrier-multirow-and-batched-mtp-prefill-pbt-test)

(def (%find-kernel ast sym)
  (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) sym))) ast))

(def (%plan-name p) (and (pair? p) (car p)))
(def (%plan-rpt p)  (and (pair? p) (cadr p)))

(def q6k-zero-barrier-multirow-and-batched-mtp-prefill-pbt-test
  (test-suite "Q6_K zero-barrier multi-row LM-head/linear & batched zero-hole MTP prefill"
    (test-case "1. Zero-barrier Q6_K LM-head (m1/m2/m4/m8) & linear (m1/m2/m4/m8) AST + catalog + schedule"
      (let ((zast (emit-zero-shift-hoisted-tiles-ast))
            (req  (kmsl-required-batch-symbols)))
        ;; All 8 Q6_K zero-barrier kernels exist in AST and required batch symbols
        (for-each
          (lambda (sym)
            (check (and (%find-kernel zast sym) #t) => #t)
            (check (and (member (symbol->string sym) req) #t) => #t))
          '(mg_qmm_zshift_q6_k_m1 mg_qmm_zshift_q6_k_m2 mg_qmm_zshift_q6_k_m4 mg_qmm_zshift_q6_k_m8
            mg_lmhead_zshift_q6_k_m1 mg_lmhead_zshift_q6_k_m2 mg_lmhead_zshift_q6_k_m4 mg_lmhead_zshift_q6_k_m8))
        ;; Unified tile catalog remains valid with zero inverted batch ranges
        (check (tile-descriptor-catalog-valid? +unified-tile-descriptors+) => #t)
        (check (tile-catalog-has-no-inverted-ranges? +unified-tile-descriptors+) => #t)
        ;; Verify dispatch solver selects zero-barrier Q6_K LM-head at B = 1 and
        ;; Paired-K BK=64 AMX (`mg_lmhead_pk_v8_f16_q6_k`) across B = 2..8 (`ST-1`), with bn >= 4!
        (for-each
          (lambda (pair)
            (let* ((B   (car pair))
                   (exp (cdr pair))
                   (p   (spec-lmhead-q6k-plan 'q6_k B #t 262144 2816)))
              (check (and (member (%plan-name p) exp) #t) => #t)
              (check (fx>= (%plan-rpt p) 4) => #t)))
          '((1 "mg_lmhead_zshift_q6_k_m1")
            (2 "mg_lmhead_zshift_q6_k_m2")
            (3 "mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128")
            (4 "mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128")
            (5 "mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128")
            (8 "mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128")))
        ;; Verify dispatch solver selects zero-barrier Q6_K m1 at B=1 and MMA at B=2..8
        (for-each
          (lambda (pair)
            (let* ((B   (car pair))
                   (exp (cdr pair))
                   (p   (spec-qmm-plan 'q6_k B #t 2816 2112)))
              (check (and (member (%plan-name p) exp) #t) => #t)))
          '((1 "mg_qmm_zshift_q6_k_m1")
            (2 "mg_qmm_zshift_q6_k_m2" "mg_qmm_pk_v8_f16_q6_k_w4" "mg_qmm_pk_v8_f16_q6_k_bk128" "mg_qmm_pk_v8_f16_q6_k")
            (4 "mg_qmm_pk_v8_f16_q6_k_w4" "mg_qmm_pk_v8_f16_q6_k_bk128" "mg_qmm_pk_v8_f16_q6_k")
            (8 "mg_qmm_pk_v8_f16_q6_k_w4" "mg_qmm_pk_v8_f16_q6_k_bk128" "mg_qmm_pk_v8_f16_q6_k")))))

    (test-case "2. Single-CB batched zero-hole MTP prompt KV sync (ChatML <= 256 toks, chunk <= 64)"
      (check +mtp-batched-prefill-sync-cap+ => 256)
      (check (mtp-effective-sync-cap #f) => 256)
      (check (mtp-effective-sync-cap #t) => 32)
      (check (mtp-batched-cb-count 0)   => 0)
      (check (mtp-batched-cb-count 1)   => 1)
      (check (mtp-batched-cb-count 64)  => 1)
      (check (mtp-batched-cb-count 75)  => 2)
      (check (mtp-batched-cb-count 256) => 4)
      ;; Zero KV holes across all uncompacted prompts tot in [2 .. 257]
      (for-each
        (lambda (tot)
          (let* ((cap   (mtp-effective-sync-cap #f))
                 (lslot (mtp-oopp-final-lslot #f tot tot))
                 (slen  (mtp-oopp-sync-len #f (- tot 1) tot tot cap))
                 (soff  (mtp-oopp-src-off #f (- tot 1) tot tot cap))
                 (sc0   (max 0 (- (- tot 1) slen))))
            (check slen => (- tot 1))
            (check sc0  => 0)
            (check (fx<= (fx+ soff slen) lslot) => #t)
            (check (mtp-kv-aligned? (fx+ sc0 slen) tot) => #t)))
        '(2 16 29 75 128 200 257))
      ;; Compacted OOPP mode preserves strict <= 32 tail bound and in-bounds srcOff
      (let* ((cap   (mtp-effective-sync-cap #t))
             (lslot (mtp-oopp-final-lslot #t 1081 320))
             (slen  (mtp-oopp-sync-len #t 1080 1081 320 cap))
             (soff  (mtp-oopp-src-off #t 1080 1081 320 cap)))
        (check slen => 32)
        (check (fx<= (fx+ soff slen) lslot) => #t)))

    (test-case "3. Inductive MTP KV alignment across speculative waves & B=1 desync detection"
      (check (mtp-kv-aligned? 0 0) => #f)
      (check (mtp-kv-aligned? 0 1) => #t)
      (check (mtp-kv-aligned? 74 75) => #t)
      (check (mtp-kv-aligned? 74 76) => #f)
      ;; Inductive preservation: keep + bonus == nAcc for all dr in [1..4], nAcc in [1..dr+1]
      (do ((dr 1 (fx+ dr 1))) ((fx> dr 4))
        (do ((na 1 (fx+ na 1))) ((fx> na (fx+ dr 1)))
          (let* ((base0 74)
                 (main0 75)
                 (keep  (fxmin na dr))
                 (bonus (if (mtp-advance-bonus-required? na dr) 1 0))
                 (base1 (fx+ base0 (fx+ keep bonus)))
                 (main1 (fx+ main0 na)))
            (check (mtp-kv-aligned? base1 main1) => #t))))
      ;; B=1 fallback wave (dr = 0) breaks alignment cleanly
      (check (mtp-advance-bonus-required? 1 0) => #f)
      (check (mtp-kv-aligned? 74 76) => #f))

    (test-case "4. Over-RAM silence-warm B=2 native MTP admission & verify cap"
      (check (mtp-overram-verify-cap #t #t #t 16) => 2)
      (check (mtp-overram-verify-cap #t #t #t 1)  => 1)
      (check (mtp-overram-verify-cap #t #t #f 16) => 3)
      (check (mtp-overram-verify-cap #f #t #t 16) => 8)
      (check (mtp-overram-verify-cap #f #f #t 16) => 16)
      ;; Cold-boot Over-RAM (< 30%), unwarmed, or desynced MUST fail closed
      (check (mtp-overram-b2-turn-admissible? #t #t #t #t 16 256)  => #f)
      (check (mtp-overram-b2-turn-admissible? #t #t #t #t 76 256)  => #f)
      (check (mtp-overram-b2-turn-admissible? #t #t #f #t 120 256) => #f)
      (check (mtp-overram-b2-turn-admissible? #t #t #t #f 120 256) => #f)
      (check (mtp-overram-b2-turn-admissible? #t #f #t #t 120 256) => #f)
      ;; Warm Split-Ind Over-RAM (>= 30%, warmed, synced) cleanly admits B=2
      (check (mtp-overram-b2-turn-admissible? #t #t #t #t 77 256)  => #t)
      (check (mtp-overram-b2-turn-admissible? #t #t #t #t 120 256) => #t)
      ;; In-RAM always admissible
      (check (mtp-overram-b2-turn-admissible? #f #f #f #f 0 0)     => #t))))
