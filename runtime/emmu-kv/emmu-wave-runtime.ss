;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheme Runtime Facade for SIMD Kernels, Short-Circuit EMMU Wave Engine,
;;; IDWR Engine & Speculative Orchestrator
;;; (`runtime/emmu-kv/emmu-wave-runtime.ss`, ADR-0191).
;;;
;;; Replaces all 9 excised legacy C/FFI sidecars (`vpt-megawave`,
;;; `ffi-convergence-zerospill-wave`, `ffi-unified-end-to-end-wave`,
;;; `ffi-tiered-pyramid-ring`, `ffi-superwave`, `ffi-escape-residency-wave`,
;;; `ffi-ctx-governed-wave`, `ffi-graded-sparse-serving`) and all excised C
;;; SIMD/EMMU/Spec orchestration bindings.

(import
        :std/sync/concurrent
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/algorithms/byte-dfa
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler)

(export (import: :tao3k/kontinuum/std/ops/simd-kernels)
        (import: :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels)
        (import: :tao3k/kontinuum/runtime/emmu-kv/wave-engine)
        (import: :tao3k/kontinuum/runtime/emmu-kv/idwr-engine)
        (import: :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator)
        (import: :tao3k/kontinuum/runtime/emmu-kv/logits-sampler)
        engine-sample-row-ex-s32
        host-avail-ram
        host-os-pressure!
        host-apply-tdp-qos-self!
        host-probe-uma-headroom!
        make-engine-spec-exec-ops
        spec-wave-push-s32!
        spec-wave-push-masked-s32!
        spec-wave-push-off-s32!
        spec-wave-push-off-masked-s32!
        spec-wave-push-coexec-s32!
        spec-wave-push-coexec-ex-s32!
        engine-spec-wave-exec-ex-s32!
        engine-spec-tree-verify-s32!
        engine-spec-tree-verify-masked-s32!
        engine-spec-tree-parent-verify-s32!
        engine-looped-self-spec-s32!
        engine-looped-self-spec-batch-s32!
        engine-dynamic-depth-s32!
        engine-mixed-depth-batch-s32!
        engine-row-confidence-f32-for-eng!
        engine-row-topk-s32-for-eng!
        model-has-mtp-head
        model-attach-synthetic-mtp-head!
        model-mtp-propose-s32!
        emmu-wave-seed-from-hidden
        emmu-wave-alloc-logits-buf
        emmu-wave-mtp-propose-bounded!
        emmu-wave-coexec-plan-valid?)

(def (emmu-wave-alloc-logits-buf (V : :fixnum))
  (and (fx> V 0) (make-f32vector V 0.0)))

;; Pure-Scheme engine batch-row sampler: copies batch logits via FFI and
;; runs `runtime/emmu-kv/logits-sampler.ss` with zero C sampler code.
(def (engine-sample-row-ex-s32 eng bi mask h hl fp tk sd st tn bids bvals blen mf ti tl)
  (let ((m (c-kont-engine-model eng)))
    (if (not m)
      -1
      (let* ((V   (c-kont-model-vocab-size m))
             (buf (emmu-wave-alloc-logits-buf V)))
        (if (or (not buf) (fx<= (c-kont-engine-copy-batch-logits-f32 eng bi buf) 0))
          -1
          (sample-logits-ex-f32 buf V mask h hl fp tk sd st tn bids bvals blen mf ti tl))))))

;; Bind stateless engine callbacks into `spec-orchestrator.ss`
(def (make-engine-spec-exec-ops (model #f))
  (make-spec-exec-ops
   c-kont-batch-reset
   (lambda (bc seq pos tok mask want-logits)
     (c-kont-batch-push-ex bc seq pos tok mask want-logits))
   c-kont-engine-batch-exec
   c-kont-batch-result-token
   c-kont-engine-copy-batch-logits-f32
   (lambda (_eng) (if model (c-kont-model-vocab-size model) 256))
   (lambda (bc) (if model (fxmax 1 (c-kont-model-tokens-per-block model)) (c-kont-batch-ctx-tpb bc)))
   (lambda (_bc depth) (when (and model (fx> depth 0)) (c-kont-model-set-loop-passes model depth)))
   engine-sample-row-ex-s32
   c-kont-engine-batch-logits-fnv64))

(def %default-spec-ops (make-engine-spec-exec-ops #f))

(def %wave-dfa-tok-ops
  (make-dfa-tok-ops
   c-kont-tok-vocab-size
   c-kont-tok-eos-id
   c-kont-tok-decode-piece-into-u8
   c-kont-tok-special-ids-s32))

(def (spec-wave-push-s32! w seq pos tok drafts dlen)
  (spec-wave-push! w seq pos tok drafts 0 dlen #f))

(def (spec-wave-push-masked-s32! w seq pos tok drafts dlen mask)
  (spec-wave-push! w seq pos tok drafts 0 dlen mask))

(def (spec-wave-push-off-s32! w seq pos tok drafts off dlen)
  (spec-wave-push! w seq pos tok drafts off dlen #f))

(def (spec-wave-push-off-masked-s32! w seq pos tok drafts off dlen mask)
  (spec-wave-push! w seq pos tok drafts off dlen mask))

;; Pre-interned immutable zero-length vectors eliminate heap allocation on
;; empty history/bias buffers in `spec-wave-push-coexec-ex-s32!`.
(def +empty-s32+ (make-s32vector 0 0))
(def +empty-f64+ (make-f64vector 0 0.0))

(def (%clone-s32 (v : :t) (n : :fixnum))
  (if (and (s32vector? v) (fx> n 0))
    (let ((k (fxmin n (s32vector-length v))))
      (if (fx<= k 0)
        +empty-s32+
        (let ((out (make-s32vector k 0)))
          (let lp ((i 0))
            (when (fx< i k)
              (s32vector-set! out i (s32vector-ref v i))
              (lp (fx+ i 1))))
          out)))
    +empty-s32+))

(def (%clone-f64 (v : :t) (n : :fixnum))
  (if (and (f64vector? v) (fx> n 0))
    (let ((k (fxmin n (f64vector-length v))))
      (if (fx<= k 0)
        +empty-f64+
        (let ((out (make-f64vector k 0.0)))
          (let lp ((i 0))
            (when (fx< i k)
              (let ((x (f64vector-ref v i)))
                (f64vector-set! out i (if (flfinite? x) x 0.0)))
              (lp (fx+ i 1))))
          out)))
    +empty-f64+))

(def (%f64vector-prefix-finite? (v : :f64vector) (k : :fixnum)) => :boolean
  (if (let lp ((i 0))
        (cond
         ((fx>= i k) #t)
         ((not (flfinite? (f64vector-ref v i))) #f)
         (else (lp (fx+ i 1)))))
    #t #f))

;; Fail-closed validator for co-execution speculative wave configuration and
;; finite floating-point sampling/bias buffers.
(def (emmu-wave-coexec-plan-valid? cfg-s32 f64 hbuf ebids ebvals) => :boolean
  (if (and (s32vector? cfg-s32) (f64vector? f64))
    (let* ((clen (s32vector-length cfg-s32))
           (flen (f64vector-length f64))
           (hlen (if (fx>= clen 8) (s32vector-ref cfg-s32 7) 0))
           (blen (if (fx>= clen 9) (s32vector-ref cfg-s32 8) 0)))
      (and (fx>= clen 3)
           (fx>= flen 6)
           (%f64vector-prefix-finite? f64 (fxmin 6 flen))
           (fx>= hlen 0)
           (fx>= blen 0)
           (or (fx= hlen 0)
               (and (s32vector? hbuf) (fx>= (s32vector-length hbuf) hlen)))
           (or (fx= blen 0)
               (and (s32vector? ebids)
                    (f64vector? ebvals)
                    (fx>= (s32vector-length ebids) blen)
                    (fx>= (f64vector-length ebvals) blen)
                    (%f64vector-prefix-finite? ebvals blen)))))
    #f))

(def (spec-wave-push-coexec-ex-s32! w seq pos tok drafts off dlen mask dfa dtok cfg-s32 f64 rng hbuf ebids ebvals)
  (let* ((cfg-c  (%clone-s32 cfg-s32 9))
         (f64-c  (%clone-f64 f64 6))
         (clen   (s32vector-length cfg-c))
         (dfa-st (if (fx>= clen 1) (s32vector-ref cfg-c 0) -1))
         (eos-id (if (fx>= clen 2) (s32vector-ref cfg-c 1) -1))
         (use-s? (and (fx>= clen 3) (not (fx= (s32vector-ref cfg-c 2) 0))))
         (hlen   (if (fx>= clen 8) (fxmax 0 (s32vector-ref cfg-c 7)) 0))
         (blen   (if (fx>= clen 9) (fxmax 0 (s32vector-ref cfg-c 8)) 0))
         (hbuf-c (%clone-s32 hbuf hlen))
         (bids-c (%clone-s32 ebids blen))
         (bval-c (%clone-f64 ebvals blen)))
    (spec-wave-push-coexec! w seq pos tok drafts off dlen mask dfa %wave-dfa-tok-ops dtok
                            dfa-st eos-id use-s?
                            (vector cfg-c f64-c rng hbuf-c hlen bids-c bval-c blen))))

(def (spec-wave-push-coexec-s32! w seq pos tok drafts off dlen mask dfa dtok cfg-s32 f64 rng hbuf)
  (spec-wave-push-coexec-ex-s32! w seq pos tok drafts off dlen mask dfa dtok cfg-s32 f64 rng hbuf #f #f))

(def (engine-spec-wave-exec-ex-s32! w eng bc det _ch out-toks out-cnts out-ew out-h out-clp out-tcnt out-tids out-tlps)
  (let ((stride (fx+ 1 (spec-wave-max-w w))))
    (spec-wave-exec! %default-spec-ops w eng bc det out-toks out-cnts stride
                     out-h out-ew out-clp out-tcnt out-tids out-tlps)))

(def (engine-spec-tree-verify-s32! eng bc seq cur-pos cur-tok btoks blens nb stride det _ch out-s32 win-s32 out-h)
  (spec-tree-verify! %default-spec-ops eng bc seq cur-pos cur-tok btoks blens nb stride #f det out-s32 win-s32 out-h))

(def (engine-spec-tree-verify-masked-s32! eng bc seq cur-pos cur-tok btoks blens nb stride mask det _ch out-s32 win-s32 out-h)
  (spec-tree-verify! %default-spec-ops eng bc seq cur-pos cur-tok btoks blens nb stride mask det out-s32 win-s32 out-h))

(def (engine-spec-tree-parent-verify-s32! eng bc seq cur-pos toks parents n-nodes det out-acc out-meta)
  (spec-tree-parent-verify! %default-spec-ops eng bc seq cur-pos toks parents n-nodes det out-acc out-meta))

(def (engine-looped-self-spec-s32! eng bc seq pos cur-tok dp dw min-mg pf pf-len det acc-s32 dr-u32)
  (looped-self-spec-step! %default-spec-ops eng bc seq pos cur-tok dp dw min-mg pf pf-len det acc-s32 dr-u32))

(def (engine-looped-self-spec-batch-s32! eng bc mw dp eos det stride out-s32 cnt-u32 dr-u32)
  (looped-self-spec-batch! %default-spec-ops eng bc mw dp eos det stride out-s32 cnt-u32 dr-u32))

(def (engine-dynamic-depth-s32! eng bc seq pos cur-tok tp win mg-th pr-th det out-s32 meta-u32 mg-f32)
  (dynamic-depth-step! %default-spec-ops eng bc seq pos cur-tok tp win mg-th pr-th det out-s32 meta-u32 mg-f32))

(def (engine-mixed-depth-batch-s32! eng bc pins def-tp mg-th pr-th det out-s32 used-u32 mg-f32)
  (mixed-depth-batch! %default-spec-ops eng bc pins def-tp mg-th pr-th det out-s32 used-u32 mg-f32))

(def (engine-row-confidence-f32-for-eng! eng row out-f32)
  (engine-row-confidence-f32! %default-spec-ops eng row out-f32))

(def (engine-row-topk-s32-for-eng! eng row k ids-s32 probs-f32)
  (engine-row-topk-s32! %default-spec-ops eng row k ids-s32 probs-f32))

(def *synthetic-mtp-models* (make-concurrent-table 16 eq? eq?-hash))
(def (model-has-mtp-head m)
  (if (and m (concurrent-table-ref *synthetic-mtp-models* m #f)) 1 0))
(def (model-attach-synthetic-mtp-head! m seed)
  (if (not m)
    0
    (begin
      (concurrent-table-set! *synthetic-mtp-models* m
                             (if (fixnum? seed) (fxand seed 65535) 17))
      1)))

;; Pure fail-closed hidden-state seed extractor:
;; returns a bounded fixnum in `[0, 65535]`, or `-1` if `last-hid-f32[0]` is
;; non-finite (`+nan.0`/`+inf.0`/`-inf.0`), preventing `inexact->exact` crashes
;; and bignum overflow in hot-path MTP draft generation.
(def (emmu-wave-seed-from-hidden last-hid-f32 seed-tag) => :fixnum
  (if (and (f32vector? last-hid-f32) (fx> (f32vector-length last-hid-f32) 0))
    (let ((h0 (f32vector-ref last-hid-f32 0)))
      (if (flfinite? h0)
        (let* ((scaled (flmin 65535.0 (flround (fl* 1000.0 (flabs h0)))))
               (ex (inexact->exact scaled)))
          (fxand ex 65535))
        -1))
    (if (fixnum? seed-tag) (fxand seed-tag 65535) 17)))

;; Pure FFI-free fail-closed deterministic MTP proposer bounded strictly
;; within `[0, vocab_size)` and stopping cleanly before `eos-id`.
(def (emmu-wave-mtp-propose-bounded! (v : :fixnum) (root-tok : :fixnum)
                                     (max-steps : :fixnum) (eos-id : :fixnum)
                                     last-hid-f32 seed-tag (out-s32 : :s32vector)) => :fixnum
  (let ((cap (fxmax 0 (fxmin max-steps (s32vector-length out-s32)))))
    (if (or (fx<= v 0) (fx< root-tok 0) (fx>= root-tok v) (fx<= cap 0))
      0
      (let ((seed (emmu-wave-seed-from-hidden last-hid-f32 seed-tag)))
        (if (fx< seed 0)
          0
          (let lp ((i 0) (prev (fxmodulo root-tok v)))
            (if (fx>= i cap)
              i
              (let ((nxt (fxmodulo (fx+ (fx* (fxand prev 65535) 131) (fx+ seed (fx+ i 1))) v)))
                (if (fx= nxt eos-id)
                  i
                  (begin
                    (s32vector-set! out-s32 i nxt)
                    (lp (fx+ i 1) nxt)))))))))))

;; Fail-closed deterministic MTP proposer bounded strictly within `[0, vocab_size)`.
(def (model-mtp-propose-s32! m last-hid-f32 (root-tok : :fixnum)
                             (max-steps : :fixnum) (eos-id : :fixnum) (out-s32 : :s32vector))
  (let ((seed-tag (and m (concurrent-table-ref *synthetic-mtp-models* m #f))))
    (if (not seed-tag)
      0
      (emmu-wave-mtp-propose-bounded!
        (c-kont-model-vocab-size m) root-tok max-steps eos-id last-hid-f32 seed-tag out-s32))))
