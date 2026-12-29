;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Continuation VM: Cooperative Wave-Quantum Runner, 0-ULP Cross-Sibling
;;; Lineage-Shared Speculative Decoding & SRFI-226 Margin-Triggered Fork Helpers
;;; (`server/scheduler-plane/features/continuation-session/continuation-vm-spec.ss`).
;;;
;;; Pure inference-engine execution helpers for `server/scheduler-plane/features/continuation-session/continuation-vm.ss`:
;;;   1. `vm-run-quantum!`: executes one bounded GPU/engine micro-quantum on the
;;;      single-writer `scheduler-loop!` thread so live continuous-batching SSE
;;;      streams interleave wave-for-wave without head-of-line stalling, while
;;;      external Actor-Fanout CPU verifiers overlap freely with GPU execution.
;;;   2. `vm-exec-spec-subwaves!`: wraps `actor-exec-spec-wave-core!` with
;;;      sub-wave batch packing (`sum(1 + dlen) <= max(max_batch, prefill_chunk)`),
;;;      ProducerDigest + `kv_scope`-salted Lineage Draft Pool proposal, and
;;;      verified cross-sibling streaming publication — guaranteeing exact 0-ULP
;;;      parity (`speculative_w > 0 == speculative_w == 0`) across greedy,
;;;      seeded SplitMix64 stochastic RLVR/GRPO, Byte-DFA, and Hybrid-GDN SSM.
;;;   3. `vm-continuation-fork-plan`: delimited-continuation counterfactual fork plan
;;;      zero-recompute counterfactual top-K selection on top-2 logprob margin drop.
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots), zero untyped wildcards.

(import (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+ fnv64-mix-u32)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        :tao3k/kontinuum/runtime/residency/vm-residency-governor
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/syntax
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-verify
        :tao3k/kontinuum/runtime/residency/features/semantic-repair-actor/actor)

(export vm-run-quantum!
        vm-with-scoped-loop-passes
        vm-compute-lineage-key
        vm-make-branch-hist
        vm-branch-hist-push!
        vm-branch-hist-reset!
        vm-branch-hist-clone
        vm-propose-branch-drafts!
        vm-publish-verified-slice!
        vm-make-spec-sampling-params
        vm-sample-wave-logits!
        vm-exec-spec-subwaves!
        vm-run-spec-rows!
        vm-continuation-fork-plan
        vm-format-branch-receipt
        vm-write-program-http-response!
        vm-record-spec-stats!
        vm-record-uncertainty-fork!
        vm-record-verifier-overlap!
        continuation-vm-spec-metrics
        reset-continuation-vm-spec-metrics!)

(def %vms-empty-bids         (make-s32vector 0 0))
(def %vms-empty-bvals        (make-f64vector 0 0.0))
(def %vms-fp64-buf           (make-f64vector 6 0.0))
(def %vms-meta-buf           (make-f64vector 2 0.0))
(def %vms-hist-buf           (make-s32vector 1 0))

(def %vm-coop-quanta         (make-atomic-fxbox 0))
(def %vm-interleaved-quanta  (make-atomic-fxbox 0))
(def %vm-verifier-overlaps   (make-atomic-fxbox 0))
(def %vm-spec-waves          (make-atomic-fxbox 0))
(def %vm-spec-drafted        (make-atomic-fxbox 0))
(def %vm-spec-accepted       (make-atomic-fxbox 0))
(def %vm-spec-lineage-pubs   (make-atomic-fxbox 0))
(def %vm-uncertainty-forks   (make-atomic-fxbox 0))
(def %vm-trunk-toks-saved    (make-atomic-fxbox 0))
(def %vm-spec-pressure-denials (make-atomic-fxbox 0))

(def (reset-continuation-vm-spec-metrics!)
  => :void
  (for-each (lambda (b) (atomic-fxbox-set! b 0 (memory-order release)))
    (list %vm-coop-quanta %vm-interleaved-quanta %vm-verifier-overlaps
          %vm-spec-waves %vm-spec-drafted %vm-spec-accepted %vm-spec-lineage-pubs
          %vm-uncertainty-forks %vm-trunk-toks-saved %vm-spec-pressure-denials))
  (void))

(def (continuation-vm-spec-metrics)
  (let* ((waves (atomic-fxbox-ref %vm-spec-waves (memory-order acquire)))
         (acc   (atomic-fxbox-ref %vm-spec-accepted (memory-order acquire))))
    (hash ("cooperative_quanta" (atomic-fxbox-ref %vm-coop-quanta (memory-order acquire)))
          ("interleaved_with_active_sse" (atomic-fxbox-ref %vm-interleaved-quanta (memory-order acquire)))
          ("verifier_overlap_runs" (atomic-fxbox-ref %vm-verifier-overlaps (memory-order acquire)))
          ("spec_waves" waves)
          ("spec_drafted_tokens" (atomic-fxbox-ref %vm-spec-drafted (memory-order acquire)))
          ("spec_accepted_tokens" acc)
          ("spec_lineage_publishes" (atomic-fxbox-ref %vm-spec-lineage-pubs (memory-order acquire)))
          ("uncertainty_forks" (atomic-fxbox-ref %vm-uncertainty-forks (memory-order acquire)))
          ("trunk_tokens_saved" (atomic-fxbox-ref %vm-trunk-toks-saved (memory-order acquire)))
          ("pressure_denials" (atomic-fxbox-ref %vm-spec-pressure-denials (memory-order acquire))))))

(def (vm-record-spec-stats! (waves : :fixnum) (drafted : :fixnum) (accepted : :fixnum))
  => :void
  (when (fx> waves 0)
    (atomic-fxbox-fetch-add! %vm-spec-waves waves (memory-order relaxed)))
  (when (fx> drafted 0)
    (atomic-fxbox-fetch-add! %vm-spec-drafted drafted (memory-order relaxed)))
  (when (fx> accepted 0)
    (atomic-fxbox-fetch-add! %vm-spec-accepted accepted (memory-order relaxed)))
  (void))

(def (vm-record-uncertainty-fork! (trunk-saved : :fixnum))
  => :void
  (atomic-fxbox-fetch-add! %vm-uncertainty-forks 1 (memory-order relaxed))
  (when (fx> trunk-saved 0)
    (atomic-fxbox-fetch-add! %vm-trunk-toks-saved trunk-saved (memory-order relaxed)))
  (void))

(def (vm-record-verifier-overlap! (st : server-state))
  => :boolean
  (using (s st :- server-state)
    (if (fx> (atomic-fxbox-ref s.active-reqs (memory-order acquire)) 0)
      (begin
        (atomic-fxbox-fetch-add! %vm-verifier-overlaps 1 (memory-order relaxed))
        #t)
      #f)))

;; Execute one single-value micro-quantum on the single-writer scheduler thread
;; (or directly in unit tests when `direct?` is `#t`).
(def (vm-run-quantum! (st : server-state) (direct? : :boolean) (thunk : :procedure))
  (atomic-fxbox-fetch-add! %vm-coop-quanta 1 (memory-order relaxed))
  (if direct?
    (thunk)
    (enqueue-scheduler-wave-quantum! st
      (lambda ()
        (using (s st :- server-state)
          (when (fx> (atomic-fxbox-ref s.active-reqs (memory-order acquire)) 0)
            (atomic-fxbox-fetch-add! %vm-interleaved-quanta 1 (memory-order relaxed))))
        (thunk)))))

;; Temporarily apply a branch group's escalated Looped-Depth strictly for the
;; duration of one GPU wave quantum so interleaved SSE traffic never observes
;; leaked `loop_passes`.
(def (vm-with-scoped-loop-passes (s : server-state) (orig-passes : :fixnum)
                                 (target-passes : :fixnum) (thunk : :procedure))
  (let ((max-p (c-kont-model-loop-max-passes s.model)))
    (if (and (fx> max-p 1) (not (fx= target-passes orig-passes)))
      (let ((eff (fxmax 1 (fxmin max-p target-passes))))
        (dynamic-wind
          (lambda () (c-kont-model-set-loop-passes s.model eff))
          thunk
          (lambda () (c-kont-model-set-loop-passes s.model orig-passes))))
      (thunk))))

;; Compute tenant- and ProducerDigest-isolated lineage key for cross-sibling
;; 0-ULP speculative drafting inside `lineage_pool.c`.
(def (vm-compute-lineage-key (pvec : :vector) (c4-receipt :~ opt-hash-table?) (scope : kv-scope))
  => :integer
  (let* ((sh-raw (and c4-receipt (json-get c4-receipt "spine_hash")))
         (base-h (if (and (integer? sh-raw) (> sh-raw 0))
                   sh-raw
                   (let ((lim (fxmin 256 (vector-length pvec))))
                     (let lp ((i 0 :- :fixnum) (h +fnv64-offset+))
                       (if (fx>= i lim)
                         (if (> h 0) h 1)
                         (lp (fx+ i 1)
                             (fnv64-mix-u32 h (vector-ref pvec i)))))))))
    (salt-lineage-key-with-producer base-h (kv-scope-composite-scope-key scope))))

;; Mutable incremental token history wrapper: `#(s32vector len pub-cursor)`.
(def (vm-make-branch-hist (pvec : :vector) (extra-cap : :fixnum))
  => :vector
  (let* ((plen (vector-length pvec))
         (cap (fxmax 16 (fx+ plen (fxmax 32 extra-cap))))
         (buf (make-s32vector cap 0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i plen)
        (s32vector-set! buf i (:- (vector-ref pvec i) :fixnum))
        (lp (fx+ i 1))))
    (vector buf plen plen)))

(def (vm-branch-hist-push! (h : :vector) (tok : :fixnum))
  => :void
  (let* ((buf (:- (vector-ref h 0) :s32vector))
         (len (:- (vector-ref h 1) :fixnum))
         (cap (s32vector-length buf)))
    (if (fx< len cap)
      (begin
        (s32vector-set! buf len tok)
        (vector-set! h 1 (fx+ len 1)))
      (let* ((ncap (fx* (fxmax 16 cap) 2))
             (nbuf (make-s32vector ncap 0)))
        (let cp ((i 0 :- :fixnum))
          (when (fx< i len)
            (s32vector-set! nbuf i (s32vector-ref buf i))
            (cp (fx+ i 1))))
        (s32vector-set! nbuf len tok)
        (vector-set! h 0 nbuf)
        (vector-set! h 1 (fx+ len 1)))))
  (void))

(def (vm-branch-hist-reset! (h : :vector) (base-len : :fixnum))
  => :void
  (vector-set! h 1 base-len)
  (vector-set! h 2 base-len)
  (void))

(def (vm-branch-hist-clone (h : :vector))
  => :vector
  (let* ((buf (:- (vector-ref h 0) :s32vector))
         (len (:- (vector-ref h 1) :fixnum))
         (pub (:- (vector-ref h 2) :fixnum))
         (cap (s32vector-length buf))
         (nbuf (make-s32vector cap 0)))
    (let cp ((i 0 :- :fixnum))
      (when (fx< i len)
        (s32vector-set! nbuf i (s32vector-ref buf i))
        (cp (fx+ i 1))))
    (vector nbuf len pub)))

(def (vm-propose-branch-drafts! (use-lineage? : :boolean) (lkey : :integer)
                                (h : :vector) (max-w : :fixnum) (out-buf : :s32vector))
  => :fixnum
  (let ((buf (:- (vector-ref h 0) :s32vector))
        (len (:- (vector-ref h 1) :fixnum)))
    (if (or (fx<= max-w 0) (fx< len 2))
      0
      (let ((nw (if (and use-lineage? (> lkey 0))
                  (lineage-pool-propose-ngram!
                    (ensure-lineage-pool!) lkey buf len max-w 2 out-buf)
                  (spec-propose-ngram! buf len max-w 2 out-buf))))
        (cond ((fx< nw 0) 0)
              ((fx> nw max-w) max-w)
              (else nw))))))

;; Publish verified newly generated tokens into the shared tenant-isolated
;; Lineage Pool with exact 1-token bigram seam overlap `[prev-1, cur)`.
(def (vm-publish-verified-slice! (use-lineage? : :boolean) (lkey : :integer)
                                 (h : :vector) (min-delta : :fixnum := 2))
  => :void
  (when (and use-lineage? (> lkey 0))
    (let* ((buf (:- (vector-ref h 0) :s32vector))
           (len (:- (vector-ref h 1) :fixnum))
           (prev (:- (vector-ref h 2) :fixnum)))
      (when (fx>= (fx- len prev) min-delta)
        (let* ((start (if (fx> prev 0) (fx- prev 1) 0))
               (n (fx- len start)))
          (when (fx>= n 2)
            (let ((tmp (make-s32vector n 0)))
              (let cp ((i 0 :- :fixnum))
                (when (fx< i n)
                  (s32vector-set! tmp i (s32vector-ref buf (fx+ start i)))
                  (cp (fx+ i 1))))
              (lineage-pool-append! (ensure-lineage-pool!) lkey tmp n 1)
              (vector-set! h 2 len)
              (atomic-fxbox-fetch-add! %vm-spec-lineage-pubs 1 (memory-order relaxed))))))))
  (void))

(def (vm-make-spec-sampling-params (temp : :flonum) (top-p : :flonum) (seed : :integer)
                                   (want-lp? : :boolean) (top-n : :fixnum))
  => sampling-params
  (make-sampling-params
    temp top-p 0.0 0
    1.0 0.0 0.0
    seed want-lp? top-n
    %vms-empty-bids %vms-empty-bvals 0))

;; Sample `wlen` completed rows from `s.engine` / `s.bctx` using Actor-Fanout
;; parallel sampling when `wlen >= 2`, single-row dense sampling when `wlen == 1`,
;; or fast GPU argmax when `need-dense?` is `#f`.
;; `row-seeds` & `row-steps` are vectors of length `wlen`; `row-masks` is a vector of bitsets/`#f`.
;; Returns `#(toks-s32 clps-f64 tcnts-s32 tids-s32 tlps-f64)`.
(def (vm-sample-wave-logits! (s : server-state) (wlen : :fixnum)
                             (row-masks : :vector) (row-seeds : :vector) (row-steps : :vector)
                             (temp : :flonum) (top-p : :flonum)
                             (need-dense? : :boolean) (top-n : :fixnum))
  => :vector
  (let ((toks  (make-s32vector wlen -1))
        (clps  (make-f64vector wlen 0.0))
        (tcnts (make-s32vector wlen 0))
        (tids  (make-s32vector (fx* wlen 20) 0))
        (tlps  (make-f64vector (fx* wlen 20) 0.0)))
    (cond
     ((and need-dense? (fx>= wlen 2))
      (let ((jobs (make-vector wlen #f)))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i wlen)
            (vector-set! jobs i
              (vector i (vector-ref row-masks i) '() #f temp top-p 0.0 0
                      1.0 0.0 0.0 (vector-ref row-seeds i) (vector-ref row-steps i)
                      top-n %vms-empty-bids %vms-empty-bvals 0))
            (lp (fx+ i 1))))
        (fanout-sample-batch!
          s.engine jobs toks clps tcnts tids tlps
          (actor-exec-cutoff 'sample) (actor-exec-pool-workers))))
     (need-dense?
      (f64vector-set! %vms-fp64-buf 0 temp)
      (f64vector-set! %vms-fp64-buf 1 top-p)
      (f64vector-set! %vms-fp64-buf 2 0.0)
      (f64vector-set! %vms-fp64-buf 3 1.0)
      (f64vector-set! %vms-fp64-buf 4 0.0)
      (f64vector-set! %vms-fp64-buf 5 0.0)
      (let* ((nt (engine-sample-row-ex-s32
                   s.engine 0 (vector-ref row-masks 0) %vms-hist-buf 0
                   %vms-fp64-buf 0 (vector-ref row-seeds 0) (vector-ref row-steps 0)
                   top-n %vms-empty-bids %vms-empty-bvals 0
                   %vms-meta-buf tids tlps))
             (tc (inexact->exact (floor (f64vector-ref %vms-meta-buf 1)))))
        (s32vector-set! toks 0 nt)
        (f64vector-set! clps 0 (f64vector-ref %vms-meta-buf 0))
        (s32vector-set! tcnts 0 tc)))
     (else
      (let lp ((i 0 :- :fixnum))
        (when (fx< i wlen)
          (s32vector-set! toks i (c-kont-batch-result-token s.bctx i))
          (lp (fx+ i 1))))))
    (vector toks clps tcnts tids tlps)))

;; Partition `descs-vec` into sub-waves fitting `batch-cap = max(max_batch, prefill_chunk)`
;; and execute each sub-wave as an atomic cooperative scheduler quantum via
;; `actor-exec-spec-wave-core!`.
;; Returns `#(ok? waves-run out-toks out-cnts out-eff-w out-hashes out-chosen-lps out-top-cnts out-top-ids out-top-lps)`.
(def (vm-exec-spec-subwaves! (st : server-state) (direct? : :boolean)
                             (orig-loop-passes : :fixnum) (eff-loop-passes : :fixnum)
                             (descs-vec : :vector) (eos : :fixnum)
                             (collect-hash? : :boolean) (out-stride : :fixnum))
  => :vector
  (using (s st :- server-state)
    (let* ((n (vector-length descs-vec))
           (raw-cap (fxmax 1 (fxmax (fxmax s.max-batch s.prefill-chunk)
                                    (fxmin (server-gpu-batch-cap)
                                           (spec-policy-desc-max-verify-rows (active-spec-policy))))))
           ;; On large decoupled-SSM models (e.g. 27B 42.75 MiB/slot Q8_0), bound
           ;; speculative sub-wave rows so `spec_ssm_ring` stays within RAM budget
           ;; (`KONTINUUM_SSM_RING_MAX_MB`, default 512 MiB -> BM=8 sweet spot).
           (ssm-sb (if (fx= (c-kont-model-ssm-decoupled s.model) 1)
                     (c-kont-model-ssm-pool-slot-bytes s.model)
                     0))
           (base-cap
            (if (fx>= ssm-sb 1048576)
              (fxmin raw-cap (active-ssm-ring-max-rows ssm-sb))
              raw-cap))
           ;; Live residency sub-wave firewall & antitone batch contraction.
           (batch-cap
            (:- (let-values (((ag? ma? lvl) (vm-residency-state)))
                  (vm-residency-spec-subwave-cap base-cap ag? ma? lvl))
                :fixnum))
           (tot-slots (fx* n out-stride))
           (out-toks (make-s32vector (fxmax 1 tot-slots) -1))
           (out-cnts (make-u32vector (fxmax 1 n) 0))
           (out-eff-w (make-u32vector (fxmax 1 n) 0))
           (out-hashes (make-u64vector (fxmax 1 tot-slots) 0))
           (out-chosen-lps (make-f64vector (fxmax 1 tot-slots) 0.0))
           (out-top-cnts (make-s32vector (fxmax 1 tot-slots) 0))
           (out-top-ids (make-s32vector (fxmax 1 (fx* tot-slots 20)) 0))
           (out-top-lps (make-f64vector (fxmax 1 (fx* tot-slots 20)) 0.0))
           (waves-run 0)
           (all-ok? (fx> batch-cap 0)))
      (unless all-ok?
        (atomic-fxbox-fetch-add! %vm-spec-pressure-denials 1 (memory-order relaxed))
        (vm-residency-governor-record-spec-denial!))
      (let chunk-lp ((lo 0 :- :fixnum))
        (when (and all-ok? (fx< lo n))
          ;; Pack maximal prefix `[lo .. hi)` whose total rows `sum(1 + dlen) <= batch-cap`.
          (let* ((hi
                  (let pk ((j lo :- :fixnum) (rows 0 :- :fixnum))
                    => :fixnum
                    (if (fx>= j n)
                      j
                      (let* ((d (:- (vector-ref descs-vec j) :vector))
                             (dl (:- (vector-ref d 5) :fixnum))
                             (need (fx+ 1 (fxmin dl (fxmax 0 (fx- batch-cap 1))))))
                        (if (and (fx> j lo) (fx> (fx+ rows need) batch-cap))
                          j
                          (pk (fx+ j 1) (fx+ rows need)))))))
                 (m (fx- hi lo))
                 (sub-descs (if (and (fx= lo 0) (fx= hi n))
                              descs-vec
                              (let ((v (make-vector m #f)))
                                (let cp ((k 0 :- :fixnum))
                                  (when (fx< k m)
                                    (vector-set! v k (vector-ref descs-vec (fx+ lo k)))
                                    (cp (fx+ k 1))))
                                v)))
                 (sub-slots (fx* m out-stride))
                 (s-toks (if (and (fx= lo 0) (fx= hi n)) out-toks (make-s32vector sub-slots -1)))
                 (s-cnts (if (and (fx= lo 0) (fx= hi n)) out-cnts (make-u32vector m 0)))
                 (s-ew   (if (and (fx= lo 0) (fx= hi n)) out-eff-w (make-u32vector m 0)))
                 (s-hash (if (and (fx= lo 0) (fx= hi n)) out-hashes (make-u64vector sub-slots 0)))
                 (s-clps (if (and (fx= lo 0) (fx= hi n)) out-chosen-lps (make-f64vector sub-slots 0.0)))
                 (s-tcnt (if (and (fx= lo 0) (fx= hi n)) out-top-cnts (make-s32vector sub-slots 0)))
                 (s-tids (if (and (fx= lo 0) (fx= hi n)) out-top-ids (make-s32vector (fx* sub-slots 20) 0)))
                 (s-tlps (if (and (fx= lo 0) (fx= hi n)) out-top-lps (make-f64vector (fx* sub-slots 20) 0.0)))
                 (rc (:- (vm-run-quantum! st direct?
                           (lambda ()
                             (vm-with-scoped-loop-passes s orig-loop-passes eff-loop-passes
                               (lambda ()
                                 (actor-exec-spec-wave-core!
                                   s.engine s.model s.bctx s.tok
                                   batch-cap s.max-seq-len
                                   (lambda (tkt bc) (await-engine-ticket-coop! s tkt bc))
                                   sub-descs eos s.deterministic-gemm collect-hash? out-stride
                                   s-toks s-cnts s-ew s-hash
                                   s-clps s-tcnt s-tids s-tlps 4)))))
                         :fixnum)))
            (set! waves-run (fx+ waves-run 1))
            (if (not (fx= rc m))
              (set! all-ok? #f)
              (begin
                (unless (and (fx= lo 0) (fx= hi n))
                  (let cp ((k 0 :- :fixnum))
                    (when (fx< k m)
                      (let ((gi (fx+ lo k))
                            (sb (fx* k out-stride))
                            (gb (fx* (fx+ lo k) out-stride)))
                        (u32vector-set! out-cnts gi (u32vector-ref s-cnts k))
                        (u32vector-set! out-eff-w gi (u32vector-ref s-ew k))
                        (let cs ((q 0 :- :fixnum))
                          (when (fx< q out-stride)
                            (let ((ss (fx+ sb q))
                                  (gs (fx+ gb q)))
                              (s32vector-set! out-toks gs (s32vector-ref s-toks ss))
                              (u64vector-set! out-hashes gs (u64vector-ref s-hash ss))
                              (f64vector-set! out-chosen-lps gs (f64vector-ref s-clps ss))
                              (s32vector-set! out-top-cnts gs (s32vector-ref s-tcnt ss))
                              (let ct ((t 0 :- :fixnum))
                                (when (fx< t 20)
                                  (s32vector-set! out-top-ids (fx+ (fx* gs 20) t)
                                                  (s32vector-ref s-tids (fx+ (fx* ss 20) t)))
                                  (f64vector-set! out-top-lps (fx+ (fx* gs 20) t)
                                                  (f64vector-ref s-tlps (fx+ (fx* ss 20) t)))
                                  (ct (fx+ t 1)))))
                            (cs (fx+ q 1)))))
                      (cp (fx+ k 1)))))
                (chunk-lp hi))))))
      (vector all-ok? waves-run out-toks out-cnts out-eff-w out-hashes
              out-chosen-lps out-top-cnts out-top-ids out-top-lps))))

;; Certified algebraic-effect counterfactual top-K candidate selector for
;; zero-recompute mid-generation uncertainty forking (`'abort-only` -> `'fast-abort`).
;; Returns a list of `(tok-id . logprob)` pairs of length `<= target-k`, placing
;; `primary-tok` first and deduplicating distinct alternative tokens from `tids`.
(def (vm-continuation-fork-plan (target-k : :fixnum) (primary-tok : :fixnum) (primary-lp : :flonum)
                                (tids : :s32vector) (tlps : :f64vector) (tcnt : :fixnum)
                                (base-off : :fixnum := 0))
  => :list
  ;; Clamp counterfactual top-K fork width under live residency pressure.
  (let ((eff-k (:- (let-values (((ag? ma? lvl) (vm-residency-state)))
                     (vm-residency-counterfactual-fork-cap target-k ag? ma? lvl))
                   :fixnum)))
    (:- (with-certified-effects
          ((vm-uncertainty-fork (req _k)
             (let* ((k    (:- (vector-ref req 0) :fixnum))
                    (ptok (:- (vector-ref req 1) :fixnum))
                    (plp  (:- (vector-ref req 2) :flonum))
                    (tv   (:- (vector-ref req 3) :s32vector))
                    (lv   (:- (vector-ref req 4) :f64vector))
                    (cnt  (:- (vector-ref req 5) :fixnum))
                    (boff (:- (vector-ref req 6) :fixnum))
                    (init (if (fx>= ptok 0) (list (cons ptok plp)) '())))
               (let lp ((i 0 :- :fixnum) (acc init :- :list))
                 => :list
                 (if (or (fx>= i cnt) (fx>= (length acc) k))
                   (reverse acc)
                   (let ((tid (s32vector-ref tv (fx+ boff i)))
                         (tlp (f64vector-ref lv (fx+ boff i))))
                     (if (or (fx< tid 0) (assv tid acc))
                       (lp (fx+ i 1) acc)
                       (lp (fx+ i 1) (cons (cons tid tlp) acc)))))))))
          (perform! 'vm-uncertainty-fork
            (vector eff-k primary-tok primary-lp tids tlps tcnt base-off)))
        :list)))

;; End-to-end 0-ULP speculative wave driver over plain per-branch info vectors:
;; each element of `rows-vec` is `#(seq pos in-tok ban-bs dfa-state rev-ids seed step turn-step hist)`.
;; Calls `(on-exhaust! i)` on execution failure, `(on-margin! i mg)` on top-2 margin check,
;; and `(on-tok! i nt clp row-fnv cur-tot)` returning `0|1` (and `(is-active? i)` predicate).
(def (vm-run-spec-rows! (st : server-state) (rows-vec : :vector) (spec : program-spec)
                        (dfa :? :t) (eos : :fixnum) (step-cap : :fixnum)
                        (total-toks-used : :fixnum) (direct? : :boolean)
                        (orig-lp : :fixnum) (eff-lp : :fixnum) (lkey : :integer)
                        (is-active? : :procedure) (on-exhaust! : :procedure)
                        (on-margin! : :procedure) (on-tok! : :procedure))
  (using (sp spec :- program-spec)
    (let* ((rlen (vector-length rows-vec))
           (max-toks (program-budget-max-tokens sp.budget))
           ;; Contract speculative width under pressure; fail closed on OPEN before alloc.
           (live-ok? (vm-residency-current-gpu-wave-admissible?))
           (gov-w (:- (let-values (((ag? ma? lvl) (vm-residency-state)))
                        (vm-residency-spec-draft-width sp.speculative-w ag? ma? lvl))
                      :fixnum)))
      (if (not live-ok?)
        (begin
          (atomic-fxbox-fetch-add! %vm-spec-pressure-denials 1 (memory-order relaxed))
          (vm-residency-governor-record-spec-denial!)
          (let ex ((i 0 :- :fixnum))
            (when (fx< i rlen) (on-exhaust! i) (ex (fx+ i 1))))
          (values 0 0 0 0))
        (let* ((out-stride (fx+ gov-w 1))
               (rem-bud (fxmax 0 (fx- max-toks total-toks-used)))
               (bud-w (fxmax 0 (fx- (fxquotient rem-bud (fxmax 1 rlen)) 1)))
               (need-dense? (or sp.return-logprobs? sp.verify-0ulp?
                                (> sp.temperature 0.0) (> sp.margin-threshold 0.0)))
               (want-lp? (or sp.return-logprobs? (> sp.margin-threshold 0.0)))
               (top-n (if want-lp? 2 0))
               (draft-buf (make-s32vector (fxmax 1 (fx* rlen gov-w)) 0))
               (tmp-db (make-s32vector (fxmax 1 gov-w) 0))
               (descs (make-vector rlen #f)))
          (let fill ((i 0 :- :fixnum))
            (when (fx< i rlen)
              (let* ((rv (:- (vector-ref rows-vec i) :vector))
                     (tstep (:- (vector-ref rv 8) :fixnum))
                     (hist (:- (vector-ref rv 9) :vector))
                     (cap-w (fxmin gov-w (fxmin (fxmax 0 (fx- step-cap tstep 1)) bud-w)))
                     (dl (vm-propose-branch-drafts! sp.use-lineage-pool? lkey hist cap-w tmp-db))
                     (doff (fx* i gov-w))
                 (sp-cfg (and need-dense?
                              (vm-make-spec-sampling-params
                                sp.temperature sp.top-p (vector-ref rv 6) want-lp? top-n))))
            (let cp ((k 0 :- :fixnum))
              (when (fx< k dl)
                (s32vector-set! draft-buf (fx+ doff k) (s32vector-ref tmp-db k))
                (cp (fx+ k 1))))
            (vector-set! descs i
              (vector (vector-ref rv 0) (vector-ref rv 1) (vector-ref rv 2)
                      draft-buf doff dl (vector-ref rv 3) dfa
                      (if dfa (vector-ref rv 4) -1) (vector-ref rv 5)
                      need-dense? sp-cfg (vector-ref rv 7))))
          (fill (fx+ i 1))))
      (let* ((sres (vm-exec-spec-subwaves!
                     st direct? orig-lp eff-lp descs eos sp.verify-0ulp? out-stride))
             (ok? (vector-ref sres 0))
             (wrun (:- (vector-ref sres 1) :fixnum))
             (out-toks (:- (vector-ref sres 2) :s32vector))
             (out-cnts (:- (vector-ref sres 3) :u32vector))
             (out-ew   (:- (vector-ref sres 4) :u32vector))
             (out-hash (:- (vector-ref sres 5) :u64vector))
             (out-clps (:- (vector-ref sres 6) :f64vector))
             (out-tcnt (:- (vector-ref sres 7) :s32vector))
             (out-tlps (:- (vector-ref sres 9) :f64vector)))
        (if (not ok?)
          (begin
            (let ex ((i 0 :- :fixnum))
              (when (fx< i rlen) (on-exhaust! i) (ex (fx+ i 1))))
            (values 0 wrun 0 0))
          (let ((gen-cnt 0) (drafted-cnt 0) (acc-drafts 0))
            (let lp ((i 0 :- :fixnum))
              (when (fx< i rlen)
                (let* ((acc (u32vector-ref out-cnts i))
                       (ew  (u32vector-ref out-ew i))
                       (base (fx* i out-stride))
                       (hist (:- (vector-ref (:- (vector-ref rows-vec i) :vector) 9) :vector)))
                  (set! drafted-cnt (fx+ drafted-cnt ew))
                  (when (fx> acc 1) (set! acc-drafts (fx+ acc-drafts (fx- acc 1))))
                  (let stp ((j 0 :- :fixnum))
                    (when (and (fx< j acc) (is-active? i))
                      (let* ((sf (fx+ base j))
                             (nt (s32vector-ref out-toks sf))
                             (clp (f64vector-ref out-clps sf))
                             (rf (if sp.verify-0ulp? (u64vector-ref out-hash sf) 0)))
                        (when (and (> sp.margin-threshold 0.0)
                                   (fx>= (s32vector-ref out-tcnt sf) 2))
                          (let ((tb (fx* sf 20)))
                            (on-margin! i (- (f64vector-ref out-tlps tb)
                                             (f64vector-ref out-tlps (fx+ tb 1))))))
                        (set! gen-cnt (fx+ gen-cnt (:- (on-tok! i nt clp rf (fx+ total-toks-used gen-cnt)) :fixnum)))
                        (stp (fx+ j 1)))))
                  (vm-publish-verified-slice! sp.use-lineage-pool? lkey hist 4))
                (lp (fx+ i 1))))
            (vm-record-spec-stats! wrun drafted-cnt acc-drafts)
            (values gen-cnt wrun drafted-cnt acc-drafts)))))))))

(def (vm-format-branch-receipt (idx : :fixnum) (seed : :integer) (status : :symbol)
                               (finish-reason : :symbol) (text : :string) (rev-ids : :list)
                               (rev-lps : :list) (verified? : :boolean) (reward : :flonum)
                               (diag : :string) (rewinds : :fixnum) (rewind-us : :flonum)
                               (loop-depth : :fixnum) (loop-esc : :fixnum)
                               (committed-pos : :fixnum) (ext-eff : :fixnum)
                               (turns-done : :fixnum) (logits-chain : :integer)
                               (ret-ids? : :boolean) (ret-lps? : :boolean))
  (let ((ht (hash ("index" idx) ("seed" seed) ("status" (symbol->string status))
                  ("finish_reason" (symbol->string finish-reason)) ("text" text)
                  ("tokens" (length rev-ids)) ("verified" verified?) ("reward" reward)
                  ("diagnostic" diag) ("rewinds" rewinds) ("rewind_us" rewind-us)
                  ("loop_depth" loop-depth) ("loop_escalations" loop-esc)
                  ("committed_output_pos" committed-pos)
                  ("external_effects_committed" ext-eff) ("turns_done" turns-done)
                  ("logits_chain_fnv64" (number->string logits-chain 16)))))
    (when ret-ids? (hash-put! ht "token_ids" (reverse rev-ids)))
    (when ret-lps? (hash-put! ht "token_logprobs" (reverse rev-lps)))
    ht))

(def (vm-write-program-http-response! (st : server-state) resp
                                      (is-chat? : :boolean) (req-id : :string)
                                      (strategy : :string) (producer-key : :string)
                                      (c4-receipt :~ opt-hash-table?) (res :~ hash-table?))
  => :void
  (using (s st :- server-state)
    (let* ((plen (:- (json-get res "prompt_tokens") :fixnum))
           (ctoks (:- (json-get res "completion_tokens") :fixnum))
           (trajs (:- (json-get res "trajectories") :list))
           (is-rlvr? (string=? strategy "rlvr_group"))
           (kont-meta (hash ("batch_invariant_0ulp" s.linear-0ulp?)
                            ("producer_key" producer-key)
                            ("continuation_vm" res))))
      (when c4-receipt
        (hash-put! kont-meta "c4_graph_kv" c4-receipt)
        (let ((as-m (json-get c4-receipt "agent_shield")))
          (when (hash-table? as-m)
            (hash-put! kont-meta "agent_shield" as-m))))
      (if is-rlvr?
        (let ((choices
               (map (lambda (tr)
                      (let ((idx (json-get tr "index"))
                            (txt (or (json-get tr "text") ""))
                            (fin (or (json-get tr "finish_reason") "stop")))
                        (if is-chat?
                          (hash ("index" idx) ("message" (hash ("role" "assistant") ("content" txt)))
                                ("finish_reason" fin))
                          (hash ("index" idx) ("text" txt) ("finish_reason" fin)))))
                    trajs)))
          (write-multi-choice-completion-response!
            resp is-chat? req-id s.model-name choices plen ctoks kont-meta))
        (write-completion-response!
          resp is-chat? req-id s.model-name
          (string->symbol (or (json-get res "winner_reason") "stop"))
          (or (json-get res "winner_text") "")
          plen ctoks kont-meta #f #f)))))
