;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; EMMU Demand-Paged Zero-Copy mmap Expert VM Governor & Gerbil-POO
;;; Hardware-Adaptive Unified-Memory Residency Policy (`REQ-EMMU-17..18`):
;;;   - Dynamically queries real host RAM (`sysctl hw.memsize`) & OS page size
;;;     (zero hardcoded 32 GiB or 16 KiB magic numbers, Rule 4a).
;;;   - Derives safe pinned shared-backbone + hot Zipf expert budgets purely from
;;;     `ModelProfile.` POO slots so `Qwen4-35B-A3B` (29.84 GiB disk) and
;;;     `Gemma-4-26B-A4B` (13.45 GiB disk) fit and even co-reside inside a
;;;     32 GiB Unified-Memory host without OS swap thrashing!
;;;   - Exposes zero-copy mmap shard attachment, Plane-B `moe_routing_sketch`
;;;     predictive `F_RDADVISE` / `MADV_WILLNEED` prefetch, tri-domain QSBR
;;;     inward-aligned `MADV_DONTNEED` eviction, and kernel `mincore()` auditing.

(import :tao3k/kontinuum/runtime/emmu-kv/platform-catalog
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/std/algorithms/residency-vm
        (only-in :clan/poo/object .o .@ .call .has?)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime host-hw-ram-mb host-process-rss-kb)
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/arena)

(export EmmuMemoryResidencyPolicy.
        (struct-out emmu-residency-plan)
        (struct-out emmu-expert-vm)
        (struct-out emmu-vm-stats)
        emmu-host-phys-mem-bytes
        emmu-os-page-bytes
        emmu-proc-phys-footprint-bytes
        emmu-plan-host-residency
        emmu-vm-create
        emmu-vm-close!
        emmu-vm-attach-shard!
        emmu-vm-register-slot!
        emmu-vm-record-routing-hit!
        emmu-vm-prefetch-by-sketch!
        emmu-vm-admit-slot!
        emmu-vm-reclaim-cold!
        emmu-vm-slot-mincore-bytes
        emmu-vm-get-stats)

(def (emmu-host-phys-mem-bytes) (* (host-hw-ram-mb) 1048576))
(def (emmu-os-page-bytes) (host-os-page-bytes))
(def (emmu-proc-phys-footprint-bytes) (* (host-process-rss-kb) 1024))

(defstruct emmu-residency-plan
  ((profile-id               : :symbol)
   (host-ram-bytes           : :fixnum)
   (safe-host-budget-bytes   : :fixnum)
   (os-page-bytes            : :fixnum)
   (n-layers                 : :fixnum)
   (n-routed-experts         : :fixnum)
   (hot-experts-per-layer    : :fixnum)
   (single-expert-bytes      : :fixnum)
   (pinned-backbone-bytes    : :fixnum)
   (max-expert-budget-bytes  : :fixnum)
   (est-total-rss-bytes      : :fixnum)
   (fits-in-host-ram?        : :boolean))
  transparent: #t
  final: #t)

(defrule (%vm-slot-or obj key default)
  (if (.has? obj key) (.@ obj key) default))

;; Pure Gerbil-POO hardware-adaptive residency policy (zero hardcoded RAM constants).
(def EmmuMemoryResidencyPolicy.
  (.o
    os-headroom-pct:      25     ; Reserve 25% of host RAM for OS + GPU wired safety
    hot-expert-ratio-pct: 12     ; Zipf hot working set (~12% of routed experts)
    min-hot-multiplier:   3      ; At least 3x Top-k experts hot per layer
    kv-emmu-reserve-mib:  256

    .bits-per-weight-x10:
      (lambda (prof)
        (let ((dt (%vm-slot-or prof weight-dtype 'q4_0)))
          (case dt
            ((ptq1_0) 18)
            ((mxfp4)  43)
            ((q4_0)   45)
            ((q8_0)   85)
            (else     45))))

    .plan:
      (lambda (prof host-ram-bytes)
        (let* ((pid       (%vm-slot-or prof profile-id 'unknown-profile))
               (h-ram     (if (> host-ram-bytes 0) host-ram-bytes (emmu-host-phys-mem-bytes)))
               (os-pg     (emmu-os-page-bytes))
               (safe-cap  (quotient (* h-ram (- 100 os-headroom-pct)) 100))
               (nl        (max 1 (%vm-slot-or prof n-layers 1)))
               (h-dim     (%vm-slot-or prof hidden-dim 2048))
               (n-exp     (%vm-slot-or prof n-routed-experts 0))
               (top-k     (%vm-slot-or prof n-experts-per-tok 1))
               (moe-dim   (%vm-slot-or prof moe-ffn-dim 512))
               (bpw10     (.bits-per-weight-x10 prof))
               ;; 3 matrices (gate, up, down) per routed expert: 3 * h_dim * moe_dim * bpw / 8
               (one-exp   (if (> n-exp 0)
                            (max os-pg (quotient (* 3 h-dim moe-dim bpw10) 80))
                            0))
               ;; Pinned shared backbone: attn + GDN + norms + shared expert + embeddings
               (vocab     (%vm-slot-or prof vocab-size 152064))
               (emb-b     (quotient (* vocab h-dim bpw10) 80))
               (non-exp-b (quotient (* nl 6 h-dim h-dim bpw10) 80))
               (pinned-b  (+ emb-b non-exp-b))
               (raw-hot   (if (> n-exp 0)
                            (min n-exp (max (* top-k min-hot-multiplier)
                                            (quotient (* n-exp hot-expert-ratio-pct) 100)))
                            0))
               (kv-res    (* kv-emmu-reserve-mib 1024 1024))
               (avail-exp (max 0 (- safe-cap pinned-b kv-res)))
               (want-exp  (* nl raw-hot one-exp))
               (cap-exp   (if (> n-exp 0) (min want-exp avail-exp) 0))
               (eff-hot   (if (and (> n-exp 0) (> one-exp 0))
                            (quotient cap-exp (* nl one-exp))
                            0))
               (tot-rss   (+ pinned-b cap-exp kv-res)))
          (make-emmu-residency-plan
           pid h-ram safe-cap os-pg nl n-exp eff-hot one-exp
           pinned-b cap-exp tot-rss (<= tot-rss safe-cap))))))

(def (emmu-plan-host-residency prof (host-ram-bytes 0) (policy-override #f))
  (let ((proto (or policy-override EmmuMemoryResidencyPolicy.)))
    (.call proto .plan prof host-ram-bytes)))

;; --- Typed True-SMP Expert VM Governor Wrappers (`REQ-EMMU-17`) ---

(defstruct emmu-expert-vm
  ((ptr           : :t)
   (slots         : :t)      ; vector of (vector layer-id expert-id pinned?)
   (n-slots       : :fixnum)
   (prefetch-hits : :fixnum))
  transparent: #t
  final: #t)

(defstruct emmu-vm-stats
  ((host-phys-mem-bytes       : :fixnum)
   (os-page-bytes             : :fixnum)
   (proc-phys-footprint-bytes : :fixnum)
   (max-expert-budget-bytes   : :fixnum)
   (pinned-backbone-bytes     : :fixnum)
   (resident-expert-bytes     : :fixnum)
   (total-mapped-bytes        : :fixnum)
   (prefetched-bytes          : :fixnum)
   (reclaimed-bytes           : :fixnum)
   (n-shards                  : :fixnum)
   (n-slots                   : :fixnum)
   (n-resident-experts        : :fixnum)
   (prefetch-hits             : :fixnum)
   (evictions                 : :fixnum))
  transparent: #t
  final: #t)

(def (emmu-vm-create (max-slots : :fixnum) (max-expert-budget-bytes : :fixnum))
  (let ((p (residency-vm-create max-slots max-expert-budget-bytes
                                os-page-bytes: (emmu-os-page-bytes)
                                host-ram-fn: emmu-host-phys-mem-bytes
                                proc-rss-fn: emmu-proc-phys-footprint-bytes)))
    (unless p (error "emmu-vm-create failed" max-slots max-expert-budget-bytes))
    (make-emmu-expert-vm p (make-vector (max 1 max-slots) #f) 0 0)))

(def (emmu-vm-close! (vm : emmu-expert-vm))
  (when (emmu-expert-vm-ptr vm)
    (residency-vm-close! (emmu-expert-vm-ptr vm))
    (emmu-expert-vm-ptr-set! vm #f)))

(def (emmu-vm-attach-shard! (vm : emmu-expert-vm) (path : :string))
  (let ((idx (residency-vm-attach-shard! (emmu-expert-vm-ptr vm) path)))
    (when (< idx 0) (error "emmu-vm-attach-shard! failed" path))
    idx))

(def (emmu-vm-register-slot! (vm : emmu-expert-vm) (shard-idx : :fixnum)
                             (file-off : :fixnum) (byte-len : :fixnum)
                             (layer-id : :fixnum) (expert-id : :fixnum)
                             (pinned? : :boolean))
  (let ((idx (residency-vm-register-slot!
              (emmu-expert-vm-ptr vm) shard-idx file-off byte-len
              layer-id expert-id pinned?)))
    (when (< idx 0) (error "emmu-vm-register-slot! failed" shard-idx file-off byte-len))
    (when (fx< idx (vector-length (emmu-expert-vm-slots vm)))
      (vector-set! (emmu-expert-vm-slots vm) idx (vector layer-id expert-id pinned?))
      (when (fx>= idx (emmu-expert-vm-n-slots vm))
        (emmu-expert-vm-n-slots-set! vm (fx+ idx 1))))
    idx))

(def (emmu-vm-record-routing-hit! (arena : emmu-arena) (emmu-slot : :fixnum) (expert-id : :fixnum))
  (= 1 (emmu-vm-record-hit-native! (emmu-arena-ptr arena) emmu-slot expert-id)))

(def (emmu-vm-prefetch-by-sketch! (vm : emmu-expert-vm) (arena : emmu-arena)
                                  (emmu-slot : :fixnum) (target-layer : :fixnum)
                                  (cpu-epoch : :fixnum) (gpu-epoch : :fixnum))
  (let ((sketch (emmu-arena-routing-sketch (emmu-arena-ptr arena) emmu-slot)))
    (if (= sketch 0)
      0
      (let ((slots (emmu-expert-vm-slots vm))
            (n     (emmu-expert-vm-n-slots vm))
            (ptr   (emmu-expert-vm-ptr vm)))
        (let loop ((i 0) (prefetched 0))
          (if (fx>= i n)
            (begin
              (emmu-expert-vm-prefetch-hits-set! vm (fx+ (emmu-expert-vm-prefetch-hits vm) prefetched))
              prefetched)
            (let ((meta (vector-ref slots i)))
              (if (and meta
                       (not (vector-ref meta 2))
                       (fx= (vector-ref meta 0) target-layer)
                       (not (= (bitwise-and sketch (arithmetic-shift 1 (bitwise-and (vector-ref meta 1) 63))) 0))
                       (= 1 (residency-vm-admit-slot! ptr i cpu-epoch gpu-epoch #f)))
                (loop (fx+ i 1) (fx+ prefetched 1))
                (loop (fx+ i 1) prefetched)))))))))

(def (emmu-vm-admit-slot! (vm : emmu-expert-vm) (vm-slot : :fixnum)
                          (cpu-epoch : :fixnum) (gpu-epoch : :fixnum)
                          (fault-in? : :boolean))
  (= 1 (residency-vm-admit-slot! (emmu-expert-vm-ptr vm) vm-slot
                                 cpu-epoch gpu-epoch fault-in?)))

(def (emmu-vm-reclaim-cold! (vm : emmu-expert-vm) (target-free-bytes : :fixnum)
                            (cpu-epoch : :fixnum) (gpu-epoch : :fixnum))
  (residency-vm-reclaim-cold! (emmu-expert-vm-ptr vm) target-free-bytes cpu-epoch gpu-epoch))

(def (emmu-vm-slot-mincore-bytes (vm : emmu-expert-vm) (vm-slot : :fixnum))
  (residency-vm-slot-resident-bytes (emmu-expert-vm-ptr vm) vm-slot))

(def (emmu-vm-get-stats (vm : emmu-expert-vm))
  (let ((v (make-u64vector 14 0)))
    (unless (= 1 (residency-vm-stats! (emmu-expert-vm-ptr vm) v))
      (error "emmu-vm-get-stats failed"))
    (make-emmu-vm-stats
     (u64vector-ref v 0) (u64vector-ref v 1) (u64vector-ref v 2)
     (u64vector-ref v 3) (u64vector-ref v 4) (u64vector-ref v 5)
     (u64vector-ref v 6) (u64vector-ref v 7) (u64vector-ref v 8)
     (u64vector-ref v 9) (u64vector-ref v 10) (u64vector-ref v 11)
     (+ (u64vector-ref v 12) (emmu-expert-vm-prefetch-hits vm)) (u64vector-ref v 13))))
