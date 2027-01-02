;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme EMMU Super32 Merkle-Sealed Prefix Deduplication & Parameterized
;;; Hybrid Layer-Graph Ping-Pong Executor (`runtime/emmu-kv/merkle-hybrid-graph.ss`, ADR-0105).
;;;
;;; 100% Model-Agnostic & Parameterized: layer count `n-layers` and periodic/explicit
;;; layer schedules (`gdn-per-gqa` or caller-supplied `layer-kinds` from model metadata)
;;; are strictly runtime Scheme parameters — zero hardcoded model names or layer counts.
;;; Layer Rank 2 (strictly above `runtime/substrate-actuators` [1] and C Substrate [0]).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ object? force-object)
        :tao3k/kontinuum/runtime/emmu-kv/superwave-pure-ops
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/async-overlap-orchestrator)

(export +emmu-layer-kind-gdn-5tier+
        +emmu-layer-kind-gqa-mix1024x+
        emmu-merkle-prefix-receipt
        make-emmu-merkle-prefix-receipt
        emmu-merkle-prefix-receipt?
        emmu-merkle-prefix-receipt-batch-size
        emmu-merkle-prefix-receipt-n-blocks
        emmu-merkle-prefix-receipt-lcp-blocks
        emmu-merkle-prefix-receipt-naive-blocks
        emmu-merkle-prefix-receipt-dedup-blocks
        emmu-merkle-prefix-receipt-saved-blocks
        emmu-merkle-prefix-receipt-phys-slot-map
        emmu-merkle-prefix-receipt-hashes
        emmu-hybrid-graph-plan
        make-emmu-hybrid-graph-plan
        emmu-hybrid-graph-plan?
        emmu-hybrid-graph-plan-n-layers
        emmu-hybrid-graph-plan-n-gdn-layers
        emmu-hybrid-graph-plan-n-gqa-layers
        emmu-hybrid-graph-plan-layer-kinds
        emmu-hybrid-graph-plan-overlap-plan
        make-periodic-hybrid-layer-schedule
        seal-and-dedup-emmu-merkle-prefix!
        compile-emmu-hybrid-layer-graph-plan/caps
        compile-emmu-hybrid-layer-graph-plan
        execute-emmu-hybrid-graph-pingpong-fanout!
        emmu-merkle-prefix-conservation-valid?
        MerkleHybridGraphContract.
        merkle-hybrid-graph-sealed?)

(def +emmu-layer-kind-gdn-5tier+    0)
(def +emmu-layer-kind-gqa-mix1024x+ 1)

(defstruct emmu-merkle-prefix-receipt
  ((batch-size    : :fixnum)
   (n-blocks      : :fixnum)
   (lcp-blocks    : :fixnum)
   (naive-blocks  : :fixnum)
   (dedup-blocks  : :fixnum)
   (saved-blocks  : :fixnum)
   (phys-slot-map : :u32vector)
   (hashes        : :u64vector))
  final: #t)

(defstruct emmu-hybrid-graph-plan
  ((n-layers     : :fixnum)
   (n-gdn-layers : :fixnum)
   (n-gqa-layers : :fixnum)
   (layer-kinds  : :u8vector)
   (overlap-plan : emmu-pingpong-overlap-plan))
  final: #t)

;; Parameterized periodic hybrid schedule builder:
;;   - `n-layers` in `[1, 128]`
;;   - `gdn-per-gqa = 0` -> pure GQA schedule of length `n-layers`
;;   - `gdn-per-gqa = k > 0` -> `k` GDN layers followed by `1` GQA layer (period `k + 1`)
(def (make-periodic-hybrid-layer-schedule (n-layers : :fixnum)
                                          (gdn-per-gqa : :fixnum := 0)) => :u8vector
  (unless (and (fx>= n-layers 1) (fx<= n-layers 128) (fx>= gdn-per-gqa 0))
    (error "make-periodic-hybrid-layer-schedule: invalid n-layers or gdn-per-gqa"
           n-layers gdn-per-gqa))
  (if (fx= gdn-per-gqa 0)
    (make-u8vector n-layers +emmu-layer-kind-gqa-mix1024x+)
    (let* ((period (fx+ gdn-per-gqa 1))
           (v      (make-u8vector n-layers +emmu-layer-kind-gdn-5tier+)))
      (let lp ((l gdn-per-gqa :- :fixnum))
        (when (fx< l n-layers)
          (u8vector-set! v l +emmu-layer-kind-gqa-mix1024x+)
          (lp (fx+ l period))))
      v)))

;; Seals all `(B * n_blocks)` Super32 blocks with tenant-bound chained FNV-64 Merkle
;; fingerprints, computes exact Longest-Common-Prefix `lcp`, and builds a formally
;; disjoint physical slot map (`blk < lcp` shared read-only; `blk >= lcp` private)!
(def (seal-and-dedup-emmu-merkle-prefix! (tok-ids-u32 : :u32vector)
                                         (branch-domains : :u32vector)
                                         (batch-size : :fixnum)
                                         (n-blocks : :fixnum)
                                         (blk-tokens : :fixnum)
                                         (layer-kind : :fixnum)) => emmu-merkle-prefix-receipt
  (unless (and (fx>= batch-size 1) (fx<= batch-size 64)
               (fx>= n-blocks 1) (fx<= n-blocks 1024)
               (fx>= blk-tokens 1)
               (or (fx= layer-kind +emmu-layer-kind-gdn-5tier+)
                   (fx= layer-kind +emmu-layer-kind-gqa-mix1024x+))
               (fx>= (u32vector-length branch-domains) batch-size)
               (fx>= (u32vector-length tok-ids-u32) (fx* (fx* batch-size n-blocks) blk-tokens)))
    (error "seal-and-dedup-emmu-merkle-prefix!: invalid dimensions, buffer lengths, or layer kind"
           batch-size n-blocks blk-tokens layer-kind))
  (let* ((total  (fx* batch-size n-blocks))
         (hashes (make-u64vector total 0))
         (lcp-v  (make-u32vector 1 0))
         (ok     (emmu-merkle-seal-wave-pure!
                   tok-ids-u32 branch-domains batch-size n-blocks blk-tokens layer-kind hashes lcp-v)))
    (unless (fx= ok 1)
      (error "seal-and-dedup-emmu-merkle-prefix!: fail-closed Merkle sealing rejected (zero domain or size)"
             batch-size n-blocks))
    (let* ((lcp   (u32vector-ref lcp-v 0))
           (naive total))
      (unless (and (fx>= lcp 0) (fx<= lcp n-blocks))
        (error "seal-and-dedup-emmu-merkle-prefix!: invalid lcp bound" lcp n-blocks))
      (let* ((dedup (fx+ lcp (fx* batch-size (fx- n-blocks lcp))))
             (saved (fx- naive dedup))
             (pmap  (make-u32vector total 0))
             (next-slot lcp))
        (let b-lp ((b 0 :- :fixnum))
          (when (fx< b batch-size)
            (let ((row (fx* b n-blocks)))
              (let k-lp ((blk 0 :- :fixnum))
                (when (fx< blk n-blocks)
                  (if (fx< blk lcp)
                    (u32vector-set! pmap (fx+ row blk) blk)
                    (begin
                      (u32vector-set! pmap (fx+ row blk) next-slot)
                      (set! next-slot (fx+ next-slot 1))))
                  (k-lp (fx+ blk 1)))))
            (b-lp (fx+ b 1))))
        (make-emmu-merkle-prefix-receipt
          batch-size n-blocks lcp naive dedup saved pmap hashes)))))

(def (compile-emmu-hybrid-layer-graph-plan/caps (caps : substrate-caps)
                                                (layer-kinds : :u8vector)
                                                (batch-size : :fixnum)
                                                (split-pos : :fixnum)
                                                (wave-domain : :fixnum)
                                                (req-domains : :u32vector)
                                                (emmu-slices : :fixnum)
                                                (ffn-slices : :fixnum)
                                                (desired-workers : :fixnum := 0)) => emmu-hybrid-graph-plan
  (let ((nl (u8vector-length layer-kinds)))
    (unless (and (fx>= nl 1) (fx<= nl 128))
      (error "compile-emmu-hybrid-layer-graph-plan/caps: invalid layer count" nl))
    (let ((gdn 0)
          (gqa 0))
      (let lp ((l 0 :- :fixnum))
        (when (fx< l nl)
          (let ((k (u8vector-ref layer-kinds l)))
            (cond
             ((fx= k +emmu-layer-kind-gdn-5tier+)    (set! gdn (fx+ gdn 1)))
             ((fx= k +emmu-layer-kind-gqa-mix1024x+) (set! gqa (fx+ gqa 1)))
             (else (error "compile-emmu-hybrid-layer-graph-plan/caps: unknown layer kind" l k))))
          (lp (fx+ l 1))))
      (let ((ovl (compile-emmu-pingpong-overlap-plan/caps
                   caps batch-size split-pos nl wave-domain req-domains
                   emmu-slices ffn-slices desired-workers)))
        (make-emmu-hybrid-graph-plan nl gdn gqa layer-kinds ovl)))))

(def (compile-emmu-hybrid-layer-graph-plan (layer-kinds : :u8vector)
                                           (batch-size : :fixnum)
                                           (split-pos : :fixnum)
                                           (wave-domain : :fixnum)
                                           (req-domains : :u32vector)
                                           (emmu-slices : :fixnum)
                                           (ffn-slices : :fixnum)
                                           (desired-workers : :fixnum := 0)) => emmu-hybrid-graph-plan
  (compile-emmu-hybrid-layer-graph-plan/caps
    (active-substrate-caps) layer-kinds batch-size split-pos wave-domain
    req-domains emmu-slices ffn-slices desired-workers))

;; Executes ANY parameterized hybrid layer schedule under Zero-Bubble Ping-Pong
;; Async Dual-Engine Overlap (`mode: 'async-dual`) or Unified Chase-Lev Stealing (`'unified-steal`).
(def (execute-emmu-hybrid-graph-pingpong-fanout! (plan : emmu-hybrid-graph-plan)
                                              (slab-pool : worker-slab-pool)
                                              (gdn-slice-fn! : :procedure)
                                              (gqa-slice-fn! : :procedure)
                                              (ffn-fn! : :procedure)
                                              (mode : :symbol := 'async-dual)) => :fixnum
  (using (p plan :- emmu-hybrid-graph-plan)
    (let* ((kinds p.layer-kinds)
           (ovl   p.overlap-plan)
           (dispatch-emmu!
             (lambda (L mb sidx)
               (if (fx= (u8vector-ref kinds L) +emmu-layer-kind-gdn-5tier+)
                 (gdn-slice-fn! L mb sidx)
                 (gqa-slice-fn! L mb sidx)))))
      (cond
       ((eq? mode 'unified-steal)
        (execute-emmu-pingpong-unified-steal-fanout! ovl slab-pool dispatch-emmu! ffn-fn!))
       ((eq? mode 'async-dual)
        (execute-emmu-pingpong-async-engine-fanout! ovl slab-pool dispatch-emmu! ffn-fn!))
       (else
        (error "execute-emmu-hybrid-graph-pingpong-fanout!: unknown execution mode" mode))))))

(def (emmu-merkle-prefix-conservation-valid? (rec : emmu-merkle-prefix-receipt)) => :boolean
  (using (r rec :- emmu-merkle-prefix-receipt)
    (let* ((expected-naive (fx* r.batch-size r.n-blocks))
           (expected-dedup (fx+ r.lcp-blocks (fx* r.batch-size (fx- r.n-blocks r.lcp-blocks))))
           (expected-saved (fx- expected-naive expected-dedup)))
      (and (fx>= r.batch-size 1)
           (fx>= r.n-blocks 1)
           (fx>= r.lcp-blocks 0)
           (fx<= r.lcp-blocks r.n-blocks)
           (fx= r.naive-blocks expected-naive)
           (fx= r.dedup-blocks expected-dedup)
           (fx= r.saved-blocks expected-saved)
           (fx= (fx+ r.dedup-blocks r.saved-blocks) r.naive-blocks)))))

(.def MerkleHybridGraphContract.
  feature-name:          'runtime-emmu-kv-merkle-hybrid-graph
  implementation-name:   'super32-merkle-prefix-dedup-and-hybrid-layer-graph
  max-layers:            128
  max-batch-size:        64
  max-blocks:            1024
  (make-periodic-hybrid-layer-schedule := make-periodic-hybrid-layer-schedule)
  (seal-and-dedup-emmu-merkle-prefix! := seal-and-dedup-emmu-merkle-prefix!)
  (compile-emmu-hybrid-layer-graph-plan/caps := compile-emmu-hybrid-layer-graph-plan/caps)
  (emmu-merkle-prefix-conservation-valid? := emmu-merkle-prefix-conservation-valid?))

(force-object MerkleHybridGraphContract.)

(def (merkle-hybrid-graph-sealed?) => :boolean
  (if (and (object? MerkleHybridGraphContract.)
           (eq? (.@ MerkleHybridGraphContract. feature-name)
                'runtime-emmu-kv-merkle-hybrid-graph)
           (fx= (.@ MerkleHybridGraphContract. max-layers) 128))
    #t
    #f))
