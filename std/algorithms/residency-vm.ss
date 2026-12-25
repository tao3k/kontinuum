;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Demand-Paged Multi-Shard Residency VM Governor
;;; (`std/algorithms/residency-vm.ss`).
;;;
;;; Formal Feature Name:        'residency-vm
;;; Formal Implementation Name: 'demand-paged-qsbr-lfu-lru-residency-governor
;;;
;;; Pure Scheme + Gerbil/Gambit stdlib (`make-completion-fifo-gate`, `file-info-size`,
;;; `call-with-input-file`, `input-port-byte-position`, `read-subu8vector`):
;;;   - Strict inward page-aligned reclamation bounds (`inward-lo`, `inward-hi`)
;;;   - Clock-Pro / LFU-LRU victim scoring (`last_use_tick + (hit_count << 4)`)
;;;   - Unconditional pinned-backbone immunity
;;;   - Tri-domain QSBR fence guard (`cpu_safe > retire_epoch && gpu_fence > retire_epoch`)
;;;   - Zero C FFI; optional host telemetry thunks injected via POO / constructor.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-file-info-type host-storage-call-with-input-file host-storage-file-info)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-read-subu8vector!) :std/sync/atomic)

(export
  +vm-max-shards+
  +vm-slot-cold+
  +vm-slot-resident+
  residency-inward-lo
  residency-inward-hi
  residency-evict-admitted?
  residency-admit-admitted?
  slc-partition-within-quota?
  slc-host-ui-headroom-mib
  (struct-out residency-vm)
  residency-vm-create
  residency-vm-close!
  residency-vm-attach-shard!
  residency-vm-register-slot!
  residency-vm-admit-slot!
  residency-vm-reclaim-cold!
  residency-vm-set-budget!
  residency-vm-slot-resident-bytes
  residency-vm-stats!
  DemandPagedResidencyGovernor. residency-vm-fault-count reset-residency-vm-fault-count!)
(def *residency-vm-fault-count* (make-atomic-fxbox 0)) (def (residency-vm-fault-count) => :fixnum (atomic-fxbox-ref *residency-vm-fault-count* (memory-order acquire))) (def (reset-residency-vm-fault-count!) => :void (atomic-fxbox-set! *residency-vm-fault-count* 0 (memory-order release)) (void)) (def (%residency-vm-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *residency-vm-fault-count* 1 (memory-order relaxed)) #f)

(def +vm-max-shards+   64)
(def +vm-slot-cold+     0)
(def +vm-slot-resident+ 1)

(def (residency-inward-lo (off : :fixnum) (ps : :fixnum)) => :fixnum
  (* (quotient (+ off (- ps 1)) ps) ps))

(def (residency-inward-hi (end : :fixnum) (ps : :fixnum)) => :fixnum
  (* (quotient end ps) ps))

(def (residency-evict-admitted? (pinned? : :boolean)
                                (cpu-safe-epoch : :fixnum)
                                (gpu-fence-epoch : :fixnum)
                                (retire-epoch : :fixnum)
                                (inward-ok? : :boolean)) => :boolean
  (and (not pinned?)
       (> cpu-safe-epoch retire-epoch)
       (> gpu-fence-epoch retire-epoch)
       inward-ok?))

(def (residency-admit-admitted? (before-bytes : :fixnum)
                                (evicted-bytes : :fixnum)
                                (slot-bytes : :fixnum)
                                (max-budget-bytes : :fixnum)) => :boolean
  (and (<= evicted-bytes before-bytes)
       (<= (+ (- before-bytes evicted-bytes) slot-bytes) max-budget-bytes)))

(defstruct vm-shard-rec
  ((path : :string)
   (len  : :fixnum))
  final: #t)

(defstruct vm-slot-rec
  ((shard-idx    : :fixnum)
   (pinned?      : :boolean)
   (file-off     : :fixnum)
   (byte-len     : :fixnum)
   (layer-id     : :fixnum)
   (expert-id    : :fixnum)
   (state        : :fixnum)
   (hit-count    : :fixnum)
   (last-tick    : :fixnum)
   (retire-epoch : :fixnum)
   (buf          : :t)) ;; #f when cold, u8vector when faulted-in
  final: #t)

(defstruct residency-vm
  ((mtx                     : :t)
   (shards                  : :vector)
   (n-shards                : :fixnum)
   (slots                   : :vector)
   (max-slots               : :fixnum)
   (n-slots                 : :fixnum)
   (os-page-bytes           : :fixnum)
   (max-expert-budget-bytes : :fixnum)
   (pinned-backbone-bytes   : :fixnum)
   (resident-expert-bytes   : :fixnum)
   (total-mapped-bytes      : :fixnum)
   (prefetched-bytes        : :fixnum)
   (reclaimed-bytes         : :fixnum)
   (tick                    : :fixnum)
   (n-resident-experts      : :fixnum)
   (prefetch-hits           : :fixnum)
   (evictions               : :fixnum)
   (host-ram-fn             : :procedure)
   (proc-rss-fn             : :procedure)
   (closed?                 : :boolean))
  final: #t)

(defrule (%with-vm-lock vm body ...)
  (with-completion-fifo-gate (residency-vm-mtx vm) body ...))

(def (%vm-lstat-info (path : :string))
  (with-catch %residency-vm-record-fault-false! (lambda () (host-storage-file-info path #f))))

(def (%fault-in-slot! (vm : residency-vm) (s : vm-slot-rec))
  (unless (u8vector? (vm-slot-rec-buf s))
    (let* ((sh  (vector-ref (residency-vm-shards vm) (vm-slot-rec-shard-idx s)))
           (off (vm-slot-rec-file-off s))
           (len (vm-slot-rec-byte-len s))
           (buf (make-u8vector len 0)))
      (with-catch
        %residency-vm-record-fault-false!
        (lambda ()
          (host-storage-call-with-input-file (vm-shard-rec-path sh)
            (lambda (p)
              (input-port-byte-position p off)
              (host-port-read-subu8vector! buf 0 len p)))
          (vm-slot-rec-buf-set! s buf))))))

(def (%evict-single-locked! (vm : residency-vm) (s : vm-slot-rec)
                            (cpu-ep : :fixnum) (gpu-ep : :fixnum)) => :fixnum
  (let* ((ps  (residency-vm-os-page-bytes vm))
         (off (vm-slot-rec-file-off s))
         (len (vm-slot-rec-byte-len s))
         (end (+ off len))
         (lo  (residency-inward-lo off ps))
         (hi  (residency-inward-hi end ps))
         (inw (and (>= lo off) (<= hi end) (= (modulo lo ps) 0) (= (modulo hi ps) 0))))
    (if (not (residency-evict-admitted? (vm-slot-rec-pinned? s) cpu-ep gpu-ep
                                        (vm-slot-rec-retire-epoch s) inw))
      0
      (begin
        (when (> hi lo)
          (residency-vm-reclaimed-bytes-set! vm (+ (residency-vm-reclaimed-bytes vm) (- hi lo))))
        (vm-slot-rec-buf-set! s #f) ;; drop slab reference so Gambit GC reclaims pages
        (vm-slot-rec-state-set! s +vm-slot-cold+)
        (vm-slot-rec-retire-epoch-set! s 0)
        (let ((cur (residency-vm-resident-expert-bytes vm)))
          (residency-vm-resident-expert-bytes-set! vm (if (>= cur len) (- cur len) 0)))
        (when (> (residency-vm-n-resident-experts vm) 0)
          (residency-vm-n-resident-experts-set! vm (- (residency-vm-n-resident-experts vm) 1)))
        (residency-vm-evictions-set! vm (+ (residency-vm-evictions vm) 1))
        len))))

(def (%reclaim-cold-locked! (vm : residency-vm) (target-free : :fixnum)
                            (cpu-ep : :fixnum) (gpu-ep : :fixnum)) => :fixnum
  (if (<= target-free 0)
    0
    (let ((slots (residency-vm-slots vm))
          (ns    (residency-vm-n-slots vm)))
      (let lp ((freed 0) (cnt 0))
        (if (>= freed target-free)
          cnt
          (let lp-v ((i 0) (best -1) (best-score #f))
            (if (fx>= i ns)
              (if (fx< best 0)
                cnt
                (let ((got (%evict-single-locked! vm (vector-ref slots best) cpu-ep gpu-ep)))
                  (if (= got 0) cnt (lp (+ freed got) (+ cnt 1)))))
              (let ((s (vector-ref slots i)))
                (if (or (vm-slot-rec-pinned? s)
                        (= (vm-slot-rec-state s) +vm-slot-cold+)
                        (<= cpu-ep (vm-slot-rec-retire-epoch s))
                        (<= gpu-ep (vm-slot-rec-retire-epoch s)))
                  (lp-v (fx+ i 1) best best-score)
                  (let ((sc (+ (vm-slot-rec-last-tick s)
                               (arithmetic-shift (vm-slot-rec-hit-count s) 4))))
                    (if (or (not best-score) (< sc best-score))
                      (lp-v (fx+ i 1) i sc)
                      (lp-v (fx+ i 1) best best-score))))))))))))

(def (residency-vm-create (max-slots : :fixnum) (max-expert-budget-bytes : :fixnum)
                          os-page-bytes: (os-page-bytes 16384)
                          host-ram-fn:   (host-ram-fn (lambda () 0))
                          proc-rss-fn:   (proc-rss-fn (lambda () 0)))
  (if (or (fx<= max-slots 0) (<= max-expert-budget-bytes 0))
    #f
    (make-residency-vm
     (make-completion-fifo-gate 'residency-vm)
     (make-vector +vm-max-shards+ #f)
     0
     (make-vector max-slots #f)
     max-slots
     0
     (max 4096 os-page-bytes)
     max-expert-budget-bytes
     0 0 0 0 0 0 0 0 0
     host-ram-fn
     proc-rss-fn
     #f)))

(def (residency-vm-close! (vm : residency-vm))
  (%with-vm-lock vm
    (unless (residency-vm-closed? vm)
      (let ((slots (residency-vm-slots vm))
            (ns    (residency-vm-n-slots vm)))
        (let lp ((i 0))
          (when (fx< i ns)
            (let ((s (vector-ref slots i)))
              (when s
                (vm-slot-rec-buf-set! s #f)
                (vm-slot-rec-state-set! s +vm-slot-cold+)
                (vm-slot-rec-retire-epoch-set! s 0)))
            (lp (fx+ i 1)))))
      (residency-vm-resident-expert-bytes-set! vm 0)
      (residency-vm-n-resident-experts-set! vm 0)
      (residency-vm-closed?-set! vm #t)))
  (void))

(def (residency-vm-attach-shard! (vm : residency-vm) (path : :string))
  (let ((info (and (fx> (string-length path) 0) (%vm-lstat-info path))))
    (if (not (and info (eq? (host-file-info-type info) 'regular)))
      -1
      (%with-vm-lock vm
        (let ((ns  (residency-vm-n-shards vm))
              (len (host-file-info-size info)))
          (if (or (residency-vm-closed? vm) (fx>= ns +vm-max-shards+) (<= len 0))
            -1
            (begin
              (vector-set! (residency-vm-shards vm) ns (make-vm-shard-rec path len))
              (residency-vm-n-shards-set! vm (fx+ ns 1))
              (residency-vm-total-mapped-bytes-set! vm (+ (residency-vm-total-mapped-bytes vm) len))
              ns)))))))

(def (residency-vm-register-slot! (vm : residency-vm) (shard-idx : :fixnum)
                                  (file-off : :fixnum) (byte-len : :fixnum)
                                  (layer-id : :fixnum) (expert-id : :fixnum)
                                  (pinned? : :boolean))
  (%with-vm-lock vm
    (let ((ns  (residency-vm-n-shards vm))
          (idx (residency-vm-n-slots vm)))
      (if (or (residency-vm-closed? vm)
              (fx< shard-idx 0)
              (fx>= shard-idx ns)
              (fx< file-off 0)
              (<= byte-len 0)
              (fx>= idx (residency-vm-max-slots vm))
              (> (+ file-off byte-len) (vm-shard-rec-len (vector-ref (residency-vm-shards vm) shard-idx))))
        -1
        (let ((s (make-vm-slot-rec
                  shard-idx pinned? file-off byte-len layer-id expert-id
                  (if pinned? +vm-slot-resident+ +vm-slot-cold+)
                  0 0 0 #f)))
          (vector-set! (residency-vm-slots vm) idx s)
          (residency-vm-n-slots-set! vm (fx+ idx 1))
          (when pinned?
            (residency-vm-pinned-backbone-bytes-set! vm (+ (residency-vm-pinned-backbone-bytes vm) byte-len)))
          idx)))))

(def (residency-vm-admit-slot! (vm : residency-vm) (slot-idx : :fixnum)
                               (cpu-ep : :fixnum) (gpu-ep : :fixnum)
                               (fault-in? : :boolean))
  (%with-vm-lock vm
    (if (or (residency-vm-closed? vm) (fx< slot-idx 0) (fx>= slot-idx (residency-vm-n-slots vm)))
      0
      (let ((s (vector-ref (residency-vm-slots vm) slot-idx))
            (t (+ (residency-vm-tick vm) 1)))
        (residency-vm-tick-set! vm t)
        (vm-slot-rec-last-tick-set! s t)
        (vm-slot-rec-hit-count-set! s (+ (vm-slot-rec-hit-count s) 1))
        (cond
          ((or (vm-slot-rec-pinned? s) (= (vm-slot-rec-state s) +vm-slot-resident+))
           (when fault-in? (%fault-in-slot! vm s))
           1)
          ((> (vm-slot-rec-byte-len s) (residency-vm-max-expert-budget-bytes vm))
           0)
          (else
           (let* ((before (residency-vm-resident-expert-bytes vm))
                  (slen   (vm-slot-rec-byte-len s))
                  (budget (residency-vm-max-expert-budget-bytes vm)))
             (when (> (+ before slen) budget)
               (%reclaim-cold-locked! vm (- (+ before slen) budget) cpu-ep gpu-ep))
             (let* ((after   (residency-vm-resident-expert-bytes vm))
                    (evicted (if (>= before after) (- before after) 0)))
               (if (not (residency-admit-admitted? before evicted slen budget))
                 0
                 (let* ((ps  (residency-vm-os-page-bytes vm))
                        (sh  (vector-ref (residency-vm-shards vm) (vm-slot-rec-shard-idx s)))
                        (lo  (* (quotient (vm-slot-rec-file-off s) ps) ps))
                        (hi  (min (vm-shard-rec-len sh)
                                  (* (quotient (+ (vm-slot-rec-file-off s) slen (- ps 1)) ps) ps))))
                   (when (> hi lo)
                     (residency-vm-prefetched-bytes-set! vm (+ (residency-vm-prefetched-bytes vm) (- hi lo))))
                   (when fault-in? (%fault-in-slot! vm s))
                   (vm-slot-rec-state-set! s +vm-slot-resident+)
                   (vm-slot-rec-retire-epoch-set! s 0)
                   (residency-vm-resident-expert-bytes-set! vm (+ after slen))
                   (residency-vm-n-resident-experts-set! vm (+ (residency-vm-n-resident-experts vm) 1))
                   1))))))))))

(def (residency-vm-reclaim-cold! (vm : residency-vm) (target-free-bytes : :fixnum)
                                 (cpu-ep : :fixnum) (gpu-ep : :fixnum))
  (%with-vm-lock vm
    (if (residency-vm-closed? vm) 0 (%reclaim-cold-locked! vm target-free-bytes cpu-ep gpu-ep))))

(def (residency-vm-set-budget! (vm : residency-vm) (new-budget : :fixnum)
                               (cpu-ep : :fixnum) (gpu-ep : :fixnum))
  (%with-vm-lock vm
    (if (or (residency-vm-closed? vm) (< new-budget 0))
      -1
      (begin
        (residency-vm-max-expert-budget-bytes-set! vm new-budget)
        (let ((res (residency-vm-resident-expert-bytes vm)))
          (if (> res new-budget)
            (%reclaim-cold-locked! vm (- res new-budget) cpu-ep gpu-ep)
            0))))))

(def (residency-vm-slot-resident-bytes (vm : residency-vm) (slot-idx : :fixnum))
  (%with-vm-lock vm
    (if (or (residency-vm-closed? vm) (fx< slot-idx 0) (fx>= slot-idx (residency-vm-n-slots vm)))
      0
      (let* ((s   (vector-ref (residency-vm-slots vm) slot-idx))
             (ps  (residency-vm-os-page-bytes vm))
             (off (vm-slot-rec-file-off s))
             (lo  (residency-inward-lo off ps))
             (hi  (residency-inward-hi (+ off (vm-slot-rec-byte-len s)) ps)))
        (if (and (> hi lo)
                 (or (u8vector? (vm-slot-rec-buf s))
                     (= (vm-slot-rec-state s) +vm-slot-resident+)))
          (- hi lo)
          0)))))

(def (residency-vm-stats! (vm : residency-vm) (out14 : :u64vector))
  (if (fx< (u64vector-length out14) 14)
    0
    ;; Invoke telemetry callbacks strictly outside VM mutex (flat depth-1 lock discipline).
    (let ((host-ram ((residency-vm-host-ram-fn vm)))
          (proc-rss ((residency-vm-proc-rss-fn vm))))
      (%with-vm-lock vm
        (u64vector-set! out14 0  host-ram)
        (u64vector-set! out14 1  (residency-vm-os-page-bytes vm))
        (u64vector-set! out14 2  proc-rss)
        (u64vector-set! out14 3  (residency-vm-max-expert-budget-bytes vm))
        (u64vector-set! out14 4  (residency-vm-pinned-backbone-bytes vm))
        (u64vector-set! out14 5  (residency-vm-resident-expert-bytes vm))
        (u64vector-set! out14 6  (residency-vm-total-mapped-bytes vm))
        (u64vector-set! out14 7  (residency-vm-prefetched-bytes vm))
        (u64vector-set! out14 8  (residency-vm-reclaimed-bytes vm))
        (u64vector-set! out14 9  (residency-vm-n-shards vm))
        (u64vector-set! out14 10 (residency-vm-n-slots vm))
        (u64vector-set! out14 11 (residency-vm-n-resident-experts vm))
        (u64vector-set! out14 12 (residency-vm-prefetch-hits vm))
        (u64vector-set! out14 13 (residency-vm-evictions vm))
        1))))

;; Shannon-Entropy Shared SLC 3-Partition Quota (`REQ-KVRS-2..3`, `REQ-EMMU-SC-5`):
;; `tlb <= 8 MiB`, `lattice <= 6 MiB`, `core <= 12 MiB`, combined `<= 24 MiB`,
;; preserving `>= 8 MiB` host WindowServer UI headroom on `>= 32 MiB` chips.
(def (slc-partition-within-quota? (tlb-mib : :fixnum)
                                  (lattice-mib : :fixnum)
                                  (core-mib : :fixnum)
                                  (chip-slc-mib 32)) => :boolean
  (let ((total (fx+ tlb-mib lattice-mib core-mib)))
    (and (fx>= tlb-mib 0) (fx<= tlb-mib 8)
         (fx>= lattice-mib 0) (fx<= lattice-mib 6)
         (fx>= core-mib 0) (fx<= core-mib 12)
         (fx<= total 24)
         (fx>= (fx- chip-slc-mib total) 8))))

(def (slc-host-ui-headroom-mib (tlb-mib : :fixnum)
                               (lattice-mib : :fixnum)
                               (core-mib : :fixnum)
                               (chip-slc-mib 32)) => :fixnum
  (fxmax 0 (fx- chip-slc-mib (fx+ tlb-mib lattice-mib core-mib))))

(.def (DemandPagedResidencyGovernor. self [AlgorithmEngineBase.])
  feature-name: 'residency-vm
  implementation-name: 'demand-paged-qsbr-lfu-lru-residency-governor
  zero-ulp-exact?: #t
  create: residency-vm-create
  close!: residency-vm-close!
  attach-shard!: residency-vm-attach-shard!
  register-slot!: residency-vm-register-slot!
  admit-slot!: residency-vm-admit-slot!
  reclaim-cold!: residency-vm-reclaim-cold!
  set-budget!: residency-vm-set-budget!
  slot-resident-bytes: residency-vm-slot-resident-bytes
  stats!: residency-vm-stats!
  slc-within-quota?: slc-partition-within-quota?
  slc-ui-headroom: slc-host-ui-headroom-mib)
