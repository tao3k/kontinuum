;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Whole-Layer EMMU Super-Wave Unification (`runtime/emmu/superwave-unify.ss`, ADR-0109).
;;;
;;; Unites the entire Kontinuum vertical stack across Plane-2 & Plane-3 without
;;; siloing or hardcoding model names/layer counts:
;;;   1. `Runtime.residency-guard` (`REQ-EMMU-60`): live hardware Mach VM available-RAM
;;;      multi-session admission + Power-Proportional SoC TDP E-Core Pacing (~1.2 W).
;;;   2. `Runtime.oopp-prefill` (`REQ-EMMU-58..61`): parameterized `OoppSuperwaveHeteroPolicy.`
;;;      disjoint N-slot ping-pong & 2-bank async CB overlap contracts.
;;;   3. `Runtime.epistemic-attention` (`ATTN-3`): live C11 `HeadRoleSplitPolicy.`
;;;      physical split (`retrieval_head_mask`) over 1,024x Mixed-KV 2D SMMLA attention.
;;;   4. `Runtime.emmu` (`ADR-0105..0108`): exact 0-ULP Subgroup/Tree Radix Merkle
;;;      Super-Wave Token Compaction (`B_logical <= 1024 -> B_unique`, `memcmp == 0`
;;;      gather/scatter) compounding multiplicatively on top of the 5,681+ tok/s
;;;      Metal VPT Super-Wave & Async Metal GPU FFN engines!

(import :clan/poo/object
        :tao3k/kontinuum/csrc/ffi-superwave
        :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/emmu-kv/superwave-pure-ops
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/emmu/metal-async-ffn)

(export +superwave-cap-merkle-compact-0ulp+
        +superwave-cap-attn3-head-role-split+
        +superwave-cap-tdp-ecore-paced+
        +superwave-cap-metal-2bank-bridge+
        emmu-superwave-unify-caps
        emmu-has-superwave-unify?
        probe-live-host-ram-headroom
        admit-whole-layer-superwave-ram?
        emmu-superwave-compaction
        make-emmu-superwave-compaction
        emmu-superwave-compaction?
        emmu-superwave-compaction-n-reqs
        emmu-superwave-compaction-seq-len
        emmu-superwave-compaction-b-logical
        emmu-superwave-compaction-b-unique
        emmu-superwave-compaction-saved-tokens
        emmu-superwave-compaction-gather-idx
        emmu-superwave-compaction-scatter-map
        emmu-superwave-compaction-unique-hashes
        emmu-superwave-compaction-ratio
        compact-emmu-merkle-superwave!
        superwave-gather-f32!
        superwave-scatter-f32!
        execute-emmu-attn3-head-role-smp!
        whole-layer-superwave-plan
        make-whole-layer-superwave-plan
        whole-layer-superwave-plan?
        whole-layer-superwave-plan-b-logical
        whole-layer-superwave-plan-b-unique
        whole-layer-superwave-plan-tdp-qos-tier
        whole-layer-superwave-plan-e-core-workers
        whole-layer-superwave-plan-gpu-slot
        whole-layer-superwave-plan-cpu-slot
        whole-layer-superwave-plan-n-slots
        whole-layer-superwave-plan-retrieval-head-mask
        whole-layer-superwave-plan-live-avail-mib
        whole-layer-superwave-plan-pressure-level
        plan-whole-layer-superwave-execution
        execute-whole-layer-superwave-unified!)

(def +superwave-cap-merkle-compact-0ulp+   1)
(def +superwave-cap-attn3-head-role-split+ 2)
(def +superwave-cap-tdp-ecore-paced+       4)
(def +superwave-cap-metal-2bank-bridge+    8)

(def (emmu-superwave-unify-caps) => :fixnum
  (superwave-unify-caps-pure))

(def (emmu-has-superwave-unify?) => :boolean
  (let ((c (emmu-superwave-unify-caps)))
    (= (bitwise-and c 7) 7)))

;; ============================================================================
;; 1. Live Hardware Available-RAM & OS Pressure Gate (REQ-EMMU-60)
;; ============================================================================

;; Returns `(values avail-mib total-mib avail-pct pressure-sym)` from live kernel VM stats.
(def (probe-live-host-ram-headroom)
  (let* ((total-b (c-kont-substrate-host-total-ram-bytes))
         (avail-b (c-kont-substrate-live-avail-ram))
         (p2      (make-u32vector 2 0))
         (ok      (c-kont-substrate-live-os-pressure p2)))
    (unless (fx= ok 1)
      (error "probe-live-host-ram-headroom: live OS VM pressure probe failed"))
    (let* ((lvl      (u32vector-ref p2 0))
           (pct      (u32vector-ref p2 1))
           (total-mb (quotient total-b (* 1024 1024)))
           (avail-mb (quotient avail-b (* 1024 1024)))
           (psym     (cond ((fx= lvl 0) 'nominal)
                           ((fx= lvl 1) 'warn)
                           (else 'critical))))
      (values avail-mb total-mb pct psym))))

(def (admit-whole-layer-superwave-ram? (model-mib : :fixnum)
                                       (min-headroom-mib : :fixnum := 4096)) => :boolean
  (if (or (fx<= model-mib 0) (fx<= min-headroom-mib 0))
    #f
    (let-values (((avail-mb _total _pct psym) (probe-live-host-ram-headroom)))
      (let* ((avail-b (c-kont-substrate-live-avail-ram))
             (plvl    (cond ((eq? psym 'nominal) 0) ((eq? psym 'warn) 1) (else 2))))
        (and (not (eq? psym 'critical))
             (fx< min-headroom-mib avail-mb)
             (fx<= (fx+ model-mib min-headroom-mib) avail-mb)
             (fx= (tdp-live-ram-admit-pure
                    (* model-mib 1048576) avail-b (* min-headroom-mib 1048576) plvl)
                  1))))))

;; ============================================================================
;; 2. Exact 0-ULP Subgroup/Tree Radix Merkle Super-Wave Compaction
;; ============================================================================

(defstruct emmu-superwave-compaction
  ((n-reqs        : :fixnum)
   (seq-len       : :fixnum)
   (b-logical     : :fixnum)
   (b-unique      : :fixnum)
   (saved-tokens  : :fixnum)
   (gather-idx    : :u32vector)
   (scatter-map   : :u32vector)
   (unique-hashes : :u64vector))
  final: #t)

(def (emmu-superwave-compaction-ratio (c : emmu-superwave-compaction)) => :flonum
  (using (x c :- emmu-superwave-compaction)
    (if (fx<= x.b-unique 0)
      1.0
      (fl/ (exact->inexact x.b-logical) (exact->inexact x.b-unique)))))

(def (compact-emmu-merkle-superwave! (tok-ids : :u32vector)
                                     (req-domains : :u32vector)
                                     (policy-hashes64 : :u64vector)
                                     (n-reqs : :fixnum)
                                     (seq-len : :fixnum)) => emmu-superwave-compaction
  (let ((b-log (fx* n-reqs seq-len)))
    (unless (and (fx>= n-reqs 1) (fx>= seq-len 1) (fx<= b-log 1024))
      (error "compact-emmu-merkle-superwave!: invalid super-wave bounds (must satisfy 1 <= n_reqs*seq_len <= 1024)"
             n-reqs seq-len b-log))
    (let* ((gidx   (make-u32vector b-log 0))
           (smap   (make-u32vector b-log 0))
           (hashes (make-u64vector b-log 0))
           (stats2 (make-u32vector 2 0))
           (ok     (emmu-merkle-compact-sw-pure!
                     tok-ids req-domains policy-hashes64 n-reqs seq-len
                     gidx smap hashes stats2)))
      (unless (fx= ok 1)
        (error "compact-emmu-merkle-superwave!: fail-closed rejection (zero domain/policy or invalid input)"
               n-reqs seq-len))
      (let ((bu (u32vector-ref stats2 0))
            (sv (u32vector-ref stats2 1)))
        (make-emmu-superwave-compaction n-reqs seq-len b-log bu sv gidx smap hashes)))))

(def (superwave-gather-f32! (x-logical : :f32vector)
                            (comp : emmu-superwave-compaction)
                            (hidden-dim : :fixnum)
                            (x-unique : :f32vector)) => :void
  (using (c comp :- emmu-superwave-compaction)
    (let ((ok (emmu-sw-gather-f32-pure!
                x-logical c.gather-idx c.b-logical c.b-unique hidden-dim x-unique)))
      (unless (fx= ok 1)
        (error "superwave-gather-f32!: gather failed" c.b-logical c.b-unique hidden-dim)))))

(def (superwave-scatter-f32! (y-unique : :f32vector)
                             (comp : emmu-superwave-compaction)
                             (hidden-dim : :fixnum)
                             (y-logical : :f32vector)) => :void
  (using (c comp :- emmu-superwave-compaction)
    (let ((ok (emmu-sw-scatter-f32-pure!
                y-unique c.scatter-map c.b-logical c.b-unique hidden-dim y-logical)))
      (unless (fx= ok 1)
        (error "superwave-scatter-f32!: scatter failed" c.b-logical c.b-unique hidden-dim)))))

;; ============================================================================
;; 3. Live C11 `ATTN-3` Head-Role Split Mixed-KV Super32 SMP Execution
;; ============================================================================

;; Executes all `n-q-heads / 2` sibling Q-head pairs across TDP-paced True-SMP
;; workers using `retrieval-head-mask` (bit `qh == 1` -> full Super32 Plane-A +
;; Mixed-KV; bit `qh == 0` -> O(sink+local) Q8_0 Hot-only 2D SMMLA fast path!).
;; Returns `(values retrieval-heads-ran local-heads-ran blocks-evaluated)`.
(def (execute-emmu-attn3-head-role-smp! (q-batch : :f32vector)
                                        (k-min-fp16 : :u16vector)
                                        (k-max-fp16 : :u16vector)
                                        (blk-dom : :u32vector)
                                        (blk-seq : :u32vector)
                                        (blk-tier : :u8vector)
                                        (k8 : :u8vector) (k8s : :f32vector)
                                        (v8 : :u8vector) (v8s : :f32vector)
                                        (k4 : :u8vector) (k4s : :f32vector)
                                        (v4 : :u8vector) (v4s : :f32vector)
                                        (req-doms : :u32vector)
                                        (B : :fixnum)
                                        (n-q-heads : :fixnum)
                                        (n-kv-heads : :fixnum)
                                        (n-blocks : :fixnum)
                                        (blk-tokens : :fixnum)
                                        (head-dim : :fixnum)
                                        (wave-domain : :fixnum)
                                        (n-sink : :fixnum)
                                        (n-local : :fixnum)
                                        (threshold : :flonum)
                                        (retrieval-head-mask : :integer)
                                        (out-batch : :f32vector)
                                        (slab-pool : worker-slab-pool)
                                        tdp-qos-tier: (qos 'efficiency-background)
                                        e-core-cap: (ecap 4))
  (unless (and (fx> n-q-heads 0) (fx= (fxmodulo n-q-heads 2) 0)
               (fx> n-kv-heads 0) (fx= (fxmodulo n-q-heads n-kv-heads) 0))
    (error "execute-emmu-attn3-head-role-smp!: invalid GQA geometry" n-q-heads n-kv-heads))
  (let* ((n-pairs (fxarithmetic-shift-right n-q-heads 1))
         (st-vec  (make-vector n-pairs #f))
         (ok-vec  (make-u32vector n-pairs 0)))
    (dynamic-wave-execute-tdp-paced-smp!
      n-pairs slab-pool
      (lambda (_wid _slab pi)
        (let ((cfg (u32vector B n-q-heads n-kv-heads pi (fx+ pi 1)
                              n-blocks blk-tokens head-dim wave-domain n-sink n-local))
              (st3 (make-u32vector 3 0)))
          (let ((ok (c-kont-substrate-emmu-attn3-head-role-qp
                      q-batch k-min-fp16 k-max-fp16 blk-dom blk-seq blk-tier
                      k8 k8s v8 v8s k4 k4s v4 v4s req-doms
                      cfg threshold retrieval-head-mask out-batch st3)))
            (u32vector-set! ok-vec pi (if (fx= ok 1) 1 0))
            (vector-set! st-vec pi st3))))
      qos ecap 1)
    (let lp ((i 0 :- :fixnum) (rh 0 :- :fixnum) (lh 0 :- :fixnum) (be 0 :- :fixnum))
      (if (fx>= i n-pairs)
        (values rh lh be)
        (begin
          (unless (fx= (u32vector-ref ok-vec i) 1)
            (error "execute-emmu-attn3-head-role-smp!: fail-closed C11 ATTN-3 pair rejection" i))
          (let ((st3 (:- (vector-ref st-vec i) :u32vector)))
            (lp (fx+ i 1)
                (fx+ rh (u32vector-ref st3 0))
                (fx+ lh (u32vector-ref st3 1))
                (fx+ be (u32vector-ref st3 2)))))))))

;; ============================================================================
;; 4. Whole-Layer Unified Super-Wave Plan & Executor
;;    (ResidencyGuard x OoppPrefill x EpistemicAttention x Runtime.emmu)
;; ============================================================================

(defstruct whole-layer-superwave-plan
  ((b-logical           : :fixnum)
   (b-unique            : :fixnum)
   (tdp-qos-tier        : :symbol)
   (e-core-workers      : :fixnum)
   (gpu-slot            : :fixnum)
   (cpu-slot            : :fixnum)
   (n-slots             : :fixnum)
   (retrieval-head-mask : :integer)
   (live-avail-mib      : :fixnum)
   (pressure-level      : :symbol))
  final: #t)

(def (plan-whole-layer-superwave-execution (b-logical : :fixnum)
                                           (b-unique : :fixnum)
                                           (top-k : :fixnum)
                                           (n-experts : :fixnum)
                                           (hidden-dim : :fixnum)
                                           (ffn-dim : :fixnum)
                                           (n-q-heads : :fixnum)
                                           (n-kv-heads : :fixnum)
                                           (n-blocks : :fixnum)
                                           (n-sink : :fixnum)
                                           (n-local : :fixnum)
                                           (retrieval-head-mask : :integer)
                                           (cpu-ecore-est-us : :fixnum)
                                           (gpu-ffn-est-us : :fixnum)
                                           (model-scratch-mib : :fixnum)
                                           (min-headroom-mib : :fixnum := 2048)
                                           (wave-epoch : :fixnum := 0)
                                           (n-slots : :fixnum := 2)
                                           (tdp-policy #f)
                                           (sw-policy #f))
  => whole-layer-superwave-plan
  ;; 1. Fail-closed Multi-Session Live Available-RAM Guard (`REQ-EMMU-60`)
  (let-values (((avail-mb _tot _pct psym) (probe-live-host-ram-headroom)))
    (unless (and (not (eq? psym 'critical))
                 (fx> model-scratch-mib 0)
                 (fx> min-headroom-mib 0)
                 (fx< min-headroom-mib avail-mb)
                 (fx<= (fx+ model-scratch-mib min-headroom-mib) avail-mb))
      (error "plan-whole-layer-superwave-execution: denied by live available-RAM guard"
             model-scratch-mib avail-mb min-headroom-mib psym))
    ;; 2. Parameterized Super-Wave OOPP & Disjoint Ping-Pong Contract (`REQ-EMMU-58..59`)
    (let* ((gcap  (if (and sw-policy (object? sw-policy)) (.@ sw-policy group-cap) 128))
           (max-b (if (and sw-policy (object? sw-policy)) (.@ sw-policy max-superwave-batch) 1024))
           (max-p (if (and sw-policy (object? sw-policy)) (.@ sw-policy max-superwave-pairs) 8192))
           (gslot (modulo wave-epoch n-slots))
           (cslot (modulo (fx+ wave-epoch 1) n-slots))
           (sw-ok (superwave-plan-valid-pure
                    b-unique n-experts top-k hidden-dim ffn-dim gcap))
           (cb-ok (async-cb-overlap-valid-pure
                    (fx+ wave-epoch 1) wave-epoch n-slots)))
      (unless (and (fx>= n-slots 2) (fx<= n-slots 8)
                   (not (fx= gslot cslot))
                   (fx>= b-unique 1) (fx<= b-unique max-b)
                   (fx<= (fx* b-unique top-k) max-p)
                   (fx= sw-ok 1) (fx= cb-ok 1))
        (error "plan-whole-layer-superwave-execution: C11 super-wave or 2-bank async CB check failed"
               b-unique n-experts top-k hidden-dim ffn-dim n-slots))
      ;; 3. Plane-2 `ATTN-3` Head-Role Split Bounds Validation
      (unless (and (fx> n-q-heads 0) (fx<= n-q-heads 64)
                   (fx> n-kv-heads 0) (fx= (fxmodulo n-q-heads n-kv-heads) 0)
                   (fx> n-blocks 0) (fx<= (fx+ n-sink n-local) n-blocks))
        (error "plan-whole-layer-superwave-execution: invalid ATTN-3 head-role geometry"
               n-q-heads n-kv-heads n-blocks n-sink n-local))
      ;; 4. Power-Proportional TDP QoS Tier Selection (`REQ-EMMU-60`)
      (let* ((res-p (if (and tdp-policy (object? tdp-policy)) (.@ tdp-policy p-cores-reserved-for-os) 8))
             (ecw   (if (and tdp-policy (object? tdp-policy)) (.@ tdp-policy e-core-workers) 4))
             (qos-c (tdp-select-qos-tier-pure cpu-ecore-est-us gpu-ffn-est-us res-p))
             (qos-sym (cond ((fx= qos-c 0) 'efficiency-background)
                            ((fx= qos-c 1) 'utility-paced)
                            (else 'interactive-performance))))
        (make-whole-layer-superwave-plan
          b-logical b-unique qos-sym ecw
          gslot cslot n-slots
          retrieval-head-mask avail-mb psym)))))

;; Whole-Layer Unified Execution:
;;   1. Exact 0-ULP Merkle Gather `X_logical[b_logical, H] -> X_unique[b_unique, H]`
;;   2. Concurrent Hardware Co-Execution on strictly disjoint slots:
;;        - GPU Slot `gpu-slot`: executes `gpu-wave-submit-fn!` on `X_unique` (`B_unique` rows!)
;;        - CPU Slot `cpu-slot` (TDP-paced 4 E-Cores ~1.2 W): executes `cpu-stage0-fn!`
;;          (30L Q8_0 I8MM GDN + 10L ATTN-3 Head-Role Split)
;;        - Await GPU Slot `gpu-slot` -> `Y_unique[b_unique, H]`
;;   3. Exact 0-ULP Scatter `Y_unique[b_unique, H] -> Y_logical[b_logical, H]`
(def (execute-whole-layer-superwave-unified! (plan : whole-layer-superwave-plan)
                                             (comp : emmu-superwave-compaction)
                                             (x-logical : :f32vector)
                                             (x-unique : :f32vector)
                                             (y-unique : :f32vector)
                                             (y-logical : :f32vector)
                                             (hidden-dim : :fixnum)
                                             (gpu-submit-fn! : :procedure)
                                             (cpu-stage0-fn! : :procedure)
                                             (gpu-await-fn! : :procedure))
  (using (p plan :- whole-layer-superwave-plan)
    (using (c comp :- emmu-superwave-compaction)
      (unless (and (fx= p.b-logical c.b-logical) (fx= p.b-unique c.b-unique))
        (error "execute-whole-layer-superwave-unified!: plan/compaction batch mismatch"))
      (superwave-gather-f32! x-logical comp hidden-dim x-unique)
      (gpu-submit-fn! p.gpu-slot x-unique c.b-unique)
      (cpu-stage0-fn! p.cpu-slot p.tdp-qos-tier p.e-core-workers p.retrieval-head-mask)
      (gpu-await-fn! p.gpu-slot y-unique c.b-unique)
      (superwave-scatter-f32! y-unique comp hidden-dim y-logical)
      (values c.b-logical c.b-unique c.saved-tokens p.tdp-qos-tier))))
