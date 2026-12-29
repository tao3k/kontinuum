;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Randomized Property-Based & Adversarial Verification Suite for:
;;;   - `CFMS-1..4`: End-to-End Compositional Neural Forward & Serving Law
;;;     (`L0` TLB `DRed` Fence, Epoch/Mask/Logit-Fenced Single-Flight Coalescing,
;;;      Live `HybridSsm` `forward-row-step!` `0-ULP` Vocab-Quotient LM-Head Fast Path,
;;;      Shared `OESTM -> DRed -> SGPT & Plane-0 Co-Routing` Zero-Zombie Composition,
;;;      and Turn-Quiescent `1/5` `LeanPoo.FFI` Selective Policy Recertification)
;;;   - `EMSUB-1..3`: `EMUU-KV` Zero-Pointer `Super32` Columnar Subsumption,
;;;     Non-Prefix Canonical Clause Equivalence Pool (`0-ULP` Relative Rotary Transport),
;;;     and Split-Merkle Delta-Cut Migration
;;; (`t/yanxu/Runtime/edvm/edvm-compositional-serving-and-canonical-cut-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops rope-neox-f32!)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/compositional-serving
        :tao3k/kontinuum/runtime/edvm/interface)

(export edvm-compositional-serving-and-canonical-cut-pbt-test)

(def (%lcg-next (seed : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand seed #xffff) 25173) 13849) #xffff))

(def (%fvec-exact-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (and (fx= (f32vector-length a) (f32vector-length b))
       (let ((n (f32vector-length a)))
         (let lp ((i 0))
           (if (fx>= i n)
             #t
             (let ((va (f32vector-ref a i))
                   (vb (f32vector-ref b i)))
               (and (fl= va vb) (eqv? va vb) (lp (fx+ i 1)))))))))

(def edvm-compositional-serving-and-canonical-cut-pbt-test
  (test-suite "Beyond-Transformer EDVM Compositional Neural Serving (CFMS) & Canonical Split-Merkle EMUU-KV PBT"

    (test-case "POO C4 Std.Contracts inheritance on EdvmCompositionalServingProto & EdvmCanonicalEmuuSubsumptionProto"
      (check (element? EdvmScopeType (.@ (.@ Edvm core) exports)) => #t)
      (for-each
        (lambda (proto)
          (check (shannon-source-channel-contract-valid? proto) => #t)
          (check (engine-contract-admissible? proto 'cfms-emsub-audit) => #t))
        (list EdvmCompositionalServingProto.
              EdvmCanonicalEmuuSubsumptionProto.)))

    (test-case "CFMS-1 & CFMS-F1c: live 32-trial HybridSsm forward-row-step! 0-ULP Vocab-Quotient fast path & masked fail-closed"
      (let* ((vsz     128)
             (hdim    16)
             (m-dense (model-create-hybrid-ssm 3 hdim 2 1 1 2 8 8 4 "SSG" 4 2 32 16 vsz 4 20261231))
             (m-vq    (model-create-hybrid-ssm 3 hdim 2 1 1 2 8 8 4 "SSG" 4 2 32 16 vsz 4 20261231))
             (_clust  (let ((lmd (model-prop m-dense 'lm-head))
                            (lmv (model-prop m-vq    'lm-head)))
                        (let vlp ((v 0))
                          (when (fx< v vsz)
                            (let jlp ((j 0))
                              (when (fx< j hdim)
                                (let* ((hot? (fx< v 16))
                                       (ax   (if hot? (fxmodulo v 4) (fx+ 4 (fxmodulo (fxquotient (fx- v 16) 8) 12))))
                                       (val  (if (fx= j ax) (if hot? 3.4 0.75) 0.0)))
                                  (f32vector-set! lmd (fx+ (fx* v hdim) j) val)
                                  (f32vector-set! lmv (fx+ (fx* v hdim) j) val)
                                  (jlp (fx+ j 1)))))
                            (vlp (fx+ v 1))))))
             (hot-ids '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15))
             (vq-idx  (vocab-quotient-build-index
                        (model-prop m-vq 'lm-head) vsz hdim hot-ids 16 (fx* hdim 4)))
             (ar-d    (emmu-arena-create 32 (model-kv-block-bytes m-dense)))
             (ar-v    (emmu-arena-create 32 (model-kv-block-bytes m-vq)))
             (sd      (emmu-seq-create ar-d 16))
             (sv      (emmu-seq-create ar-v 16))
             (bset    (vocab-bitset-create vsz)))
        (model-set-prop! m-vq 'vocab-quotient-index vq-idx)
        (vocab-bitset-clear-all! bset)
        (vocab-bitset-allow! bset 19)
        (vocab-bitset-allow! bset 73)
        (vocab-bitset-allow! bset 109)
        (let lp ((pos 0) (s 17389))
          (when (fx< pos 24)
            (let* ((s1   (%lcg-next s))
                   (tok  (fxmodulo s1 vsz))
                   (msk  (cond ((fx= (fxmodulo pos 7) 6) bset)
                               ((fx= (fxmodulo pos 5) 4) #b10101000)
                               (else 0)))
                   (wlg? (fx= (fxmodulo pos 9) 8)))
              (let-values (((td ld fd) (forward-row-step! m-dense sd pos tok msk wlg? 0 3 #f))
                           ((tv lv fv) (forward-row-step! m-vq    sv pos tok msk wlg? 0 3 #f)))
                (check tv => td)
                (when wlg?
                  (check fv => fd)
                  (check (%fvec-exact-eq? lv ld) => #t)))
              (lp (fx+ pos 1) s1))))
        (check (< (model-prop m-vq 'vq-dram-bytes-read 0)
                  (model-prop m-vq 'vq-full-lmhead-bytes 0)) => #t)
        (emmu-seq-release-all! sd)
        (emmu-seq-release-all! sv)
        (emmu-arena-destroy! ar-d)
        (emmu-arena-destroy! ar-v)
        (model-destroy! m-dense)
        (model-destroy! m-vq)))

    (test-case "CFMS-1..4 & CFMS-F1a/F1b/F2: adversarial fences, zero-zombie defeat composition, batch coalescing & 1/5 recert"
      (reset-compositional-serving-metrics!)
      ;; CFMS-F1a: stale `dredEpoch` / `retractedClauseMask` rejected by `L0` TLB
      (let ((c0 (make-cfms-row-identity 101 2 1 0 77 0 #f))
            (l1 (make-cfms-row-identity 101 2 2 2 77 0 #f)))
        (check (cfms-l0-entry-admissible? c0 l1) => #f))
      ;; CFMS-F1b: Single-Flight rejects grammar-mask mismatch or uncovered `want-logits?`
      (let ((lead-unmasked (make-cfms-row-identity 202 3 1 0 88 0 #f))
            (foll-masked   (make-cfms-row-identity 202 3 1 0 88 9991 #f))
            (foll-logits   (make-cfms-row-identity 202 3 1 0 88 0 #t)))
        (check (cfms-single-flight-coalescable? lead-unmasked foll-masked) => #f)
        (check (cfms-single-flight-coalescable? lead-unmasked foll-logits) => #f))
      ;; CFMS-2: exhaustive defeat/epoch/base-core sweep -> 0 zombie KV, 0 zombie expert, 0 Base-Core eviction
      (for-each
        (lambda (oep)
          (for-each
            (lambda (sep)
              (for-each
                (lambda (cep)
                  (for-each
                    (lambda (def?)
                      (for-each
                        (lambda (bc?)
                          (let ((v (cfms-evaluate-shared-defeat-fence oep sep cep def? bc?)))
                            (check (cfms-shared-defeat-verdict-zombie-kv-mounts v) => 0)
                            (check (cfms-shared-defeat-verdict-zombie-expert-stagings v) => 0)
                            (check (cfms-shared-defeat-verdict-base-core-evictions v) => 0)))
                        '(#f #t)))
                    '(#f #t)))
                '(4 5)))
            '(4 5)))
        '(5))
      ;; CFMS-3 + CFMS-4: batch promotion (`follower want-logits? -> leader want-logits?`), 0 double frees & 1/5 LeanPoo recert
      (let* ((cap      (make-native-leanpoo-proof-kernel-capability))
             (id-l0    (make-cfms-row-identity 55 1 1 0 11 0 #f))
             (id-sf-f  (make-cfms-row-identity 55 1 1 0 22 0 #f))
             (id-sf-t  (make-cfms-row-identity 55 1 1 0 22 0 #t))
             (lg-vec   (make-f32vector 16 1.5))
             (calls    0)
             (thunk    (lambda (want-lg?)
                         (set! calls (fx+ calls 1))
                         (values 7 (if want-lg? lg-vec #f) 512 1024)))
             (rows     (list (make-cfms-batch-row 'a0 id-l0 thunk 4 4096 4096)
                             (make-cfms-batch-row 'a1 id-sf-f thunk 4 4096 4096)
                             (make-cfms-batch-row 'a2 id-sf-t thunk 4 4096 4096)
                             (make-cfms-batch-row 'a3 id-sf-f thunk 4 4096 4096)))
             (pool     (linear-dma-pool-create 2))
             (mq       (make-micro-quantum-config 250 5 180 500))
             (hsrc     (make-f32vector 64 0.5))
             (hdst     (make-f32vector 64 0.0))
             (rcpt     (cfms-serve-neural-batch!
                         rows (list (make-cfms-l0-entry id-l0 3)) pool mq hsrc hdst 1000))
             (outs     (cfms-batch-receipt-outcomes rcpt)))
        (check calls => 1)
        (check (map cfms-row-outcome-token outs) => '(3 7 7 7))
        (check (cfms-row-outcome-logits (list-ref outs 1)) => #f)
        (check (f32vector? (cfms-row-outcome-logits (list-ref outs 2))) => #t)
        (check (cfms-batch-receipt-linear-dma-double-frees rcpt) => 0)
        (check (cfms-batch-receipt-preempt-copied-bytes rcpt) => 0)
        (check (< (cfms-batch-receipt-composed-layer-evals rcpt)
                  (cfms-batch-receipt-naive-layer-evals rcpt)) => #t)
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
              ;; Mid-wave (`active-waves = 1`) rejected fail-closed
              (let-values (((mid-ok? _mp _mc) (cfms-recertify-compositional-policy! obl5 1 64 512)))
                (check mid-ok? => #f))
              ;; Quiescent (`active-waves = 0`) recertifies ONLY 1/5 (`#b00001`)
              (let-values (((q-ok? pend cert) (cfms-recertify-compositional-policy! obl5 0 64 512)))
                (check q-ok? => #t)
                (check pend => #b00001)
                (check cert => #b11111)))))))

    (test-case "EMSUB-1..3: zero-pointer Super32 audit, 0-ULP rotary transport, cross-epoch fence & Split-Merkle delta cut"
      (reset-canonical-cut-metrics!)
      (let ((aud (emuu-super32-columnar-dominance-audit
                   64 192 16 16384 16 '(0 1 2 3 4 5) even? even?)))
        (check (emuu-columnar-audit-receipt-strictly-dominant? aud) => #t)
        (check (emuu-columnar-audit-receipt-emuu-tombstone-bytes aud) => 0))
      ;; 0-ULP relative rotary transport parity across multi-head pre-RoPE K vectors
      (let ((k-raw (f32vector 1.2 -0.7 0.4 2.1 -1.5 0.8 0.3 -0.9))
            (k-tr  (make-f32vector 8 0.0))
            (k-ref (make-f32vector 8 0.0)))
        (emuu-transport-rotary-f32! k-raw k-tr 2 4 32 148 10000.0)
        (rope-neox-f32! k-raw 0 k-ref 0 4 148 10000.0)
        (rope-neox-f32! k-raw 4 k-ref 4 4 148 10000.0)
        (check (%fvec-exact-eq? k-tr k-ref) => #t))
      ;; Cross-epoch canonical pool fail-closed fence & non-prefix DAG savings
      (let* ((pool (emuu-canonical-pool-create))
             (slab (make-u8vector 256 42))
             (ent  (emuu-canonical-pool-intern! pool 1 2 0 slab))
             (dig  (emuu-canonical-clause-key-clause-digest (emuu-canonical-slab-entry-key ent))))
        (check (and (emuu-canonical-pool-lookup pool (make-emuu-canonical-clause-key 1 2 dig)) #t) => #t)
        (check (emuu-canonical-pool-lookup pool (make-emuu-canonical-clause-key 1 3 dig)) => #f)
        (check (emuu-canonical-pool-lookup pool (make-emuu-canonical-clause-key 2 2 dig)) => #f))
      (let-values (((emuu-b radix-b saved-b gain) (emuu-canonical-nonprefix-dag-savings 4 32 16384)))
        (check (< emuu-b radix-b) => #t)
        (check (> saved-b 0) => #t)
        (check (> gain 1.0) => #t))
      ;; Live Split-Merkle delta-cut migration over two independent `emmu-slab-arena` instances
      (let* ((cap    (make-native-leanpoo-proof-kernel-capability))
             (ar-src (emmu-arena-create 16 512))
             (ar-dst (emmu-arena-create 16 512))
             (s-src  (emmu-seq-create ar-src 8))
             (s-dst  (emmu-seq-create ar-dst 8))
             (pool   (emuu-canonical-pool-create))
             (b0     (make-u8vector 512 11))
             (b1     (make-u8vector 512 22))
             (b2     (make-u8vector 512 33)))
        (for-each
          (lambda (buf)
            (let ((bid (emmu-seq-append-new-block! s-src)))
              (emmu-slab-write-bytes! ar-src bid buf 0 512)))
          (list b0 b1 b2))
        (emuu-canonical-pool-intern! pool 1 1 0 b0)
        (emuu-canonical-pool-intern! pool 1 1 32 b1)
        (let* ((pkt     (emuu-split-merkle-build-delta-packet ar-src s-src pool 1 1 32 32))
               (hyd-ok? (emuu-split-merkle-hydrate-cut! ar-dst s-dst pool pkt)))
          (check hyd-ok? => #t)
          (check (emuu-split-merkle-cut-packet-shared-slabs-on-peer pkt) => 2)
          (check (emuu-split-merkle-cut-packet-missing-delta-slabs pkt) => 1)
          (check (< (emuu-split-merkle-cut-packet-split-merkle-wire-bytes pkt)
                    (emuu-split-merkle-cut-packet-monolithic-wire-bytes pkt)) => #t)
          (check (emuu-seqs-bit-identical? ar-src s-src ar-dst s-dst) => #t))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
              (let-values (((ok? pend cert) (emuu-subsumption-selective-recertify! obl5 32 512)))
                (check ok? => #t)
                (check pend => #b00001)
                (check cert => #b11111)))))
        (emmu-seq-release-all! s-src)
        (emmu-seq-release-all! s-dst)
        (emmu-arena-destroy! ar-src)
        (emmu-arena-destroy! ar-dst)))))
