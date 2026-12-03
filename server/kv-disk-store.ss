;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-3 Content-Addressed Persistent NVMe/Disk KV Prefix Store Bridge
;;; (`server/kv-disk-store.ss`, ADR-0017; Quint Spec #25; Lean Thms 83--86).
;;; Wraps `csrc/core/arena_disk.c` with model/backend/dtype-fenced domain keys,
;;; strictly typed u32 token marshalling, and atomic metrics counters.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/smp-pool
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/serve-types)

(export configure-kv-disk-store!
        shutdown-kv-disk-store!
        kv-disk-store-enabled?
        kv-disk-persist-prefix!
        kv-disk-restore-prefix!
        kv-disk-pin-cartridge!
        kv-disk-hydrate-cartridge!
        smp-parallel-disk-persist-prefix!
        smp-parallel-disk-hydrate-prefix!
        smp-disk-persist-waves-count
        smp-disk-hydrate-waves-count
        record-disk-cartridge-hit!
        record-disk-cartridge-persist!
        kv-disk-store-metrics
        reset-kv-disk-store-stats!)

(def *disk-store*            #f)
(def *disk-root-dir*         "")
(def *disk-engine-prefix*    "")
(def *disk-ssm-decoupled?*   #f)
(def *disk-tokens-per-block* 0)
(def *disk-restore-hits*     (make-atomic-fxbox 0))
(def *disk-persist-calls* (make-atomic-fxbox 0))
(def *disk-cartridge-hits* (make-atomic-fxbox 0))
(def *disk-cartridge-tokens* (make-atomic-fxbox 0))
(def *disk-cartridge-persists* (make-atomic-fxbox 0))
(def *disk-smp-persist-waves* (make-fx-counter 0))
(def *disk-smp-hydrate-waves* (make-fx-counter 0))
(def *disk-restore-ms*    0.0)

(def (record-disk-cartridge-hit! (tokens : :fixnum))
  => :void
  (atomic-fxbox-fetch-add! *disk-cartridge-hits* 1 (memory-order relaxed))
  (when (fx> tokens 0)
    (atomic-fxbox-fetch-add! *disk-cartridge-tokens* tokens (memory-order relaxed)))
  (void))

(def (record-disk-cartridge-persist!)
  => :void
  (atomic-fxbox-fetch-add! *disk-cartridge-persists* 1 (memory-order relaxed))
  (void))

(def (smp-disk-persist-waves-count) => :fixnum
  (fx-counter-ref *disk-smp-persist-waves*))

(def (smp-disk-hydrate-waves-count) => :fixnum
  (fx-counter-ref *disk-smp-hydrate-waves*))

(def (reset-kv-disk-store-stats!)
  => :void
  (atomic-fxbox-set! *disk-restore-hits* 0 (memory-order release))
  (atomic-fxbox-set! *disk-persist-calls* 0 (memory-order release))
  (atomic-fxbox-set! *disk-cartridge-hits* 0 (memory-order release))
  (atomic-fxbox-set! *disk-cartridge-tokens* 0 (memory-order release))
  (atomic-fxbox-set! *disk-cartridge-persists* 0 (memory-order release))
  (fx-counter-set! *disk-smp-persist-waves* 0)
  (fx-counter-set! *disk-smp-hydrate-waves* 0)
  (set! *disk-restore-ms* 0.0)
  (void))

(def (kv-disk-store-enabled?)
  => :boolean
  (if *disk-store* #t #f))

(def (configure-kv-disk-store! (st : server-state)
                               (root-dir :? :string)
                               (max-mb : :fixnum := 1024)
                               (do-fsync? : :boolean := #f))
  => :boolean
  (shutdown-kv-disk-store!)
  (reset-kv-disk-store-stats!)
  (if (or (not root-dir) (fx= (string-length root-dir) 0))
    #f
    (using (s st :- server-state)
      (let* ((kv-dt    (c-kont-model-kv-dtype s.model))
             (sk       (c-kont-model-state-kind s.model))
             (ssm-dec? (fx= (c-kont-model-ssm-decoupled s.model) 1))
             (ssm-sb   (c-kont-model-ssm-pool-slot-bytes s.model))
             (max-b    (* (max 1 max-mb) 1048576))
             (ds       (c-kont-disk-store-create
                         root-dir max-b s.bytes-per-block s.tokens-per-block
                         kv-dt sk (if do-fsync? 1 0))))
        (if ds
          (begin
            (set! *disk-store* ds)
            (set! *disk-root-dir* root-dir)
            (set! *disk-ssm-decoupled?* ssm-dec?)
            (set! *disk-tokens-per-block* s.tokens-per-block)
            (set! *disk-engine-prefix*
                  (string-append s.model-name "|"
                                 (c-kont-engine-backend-name s.engine) "|"
                                 (c-kont-dtype-name (c-kont-model-weight-dtype s.model)) "|"
                                 (c-kont-dtype-name kv-dt) "|"
                                 s.linear-mode "|"
                                 (if s.linear-0ulp? "0ulp" "non0ulp") "|"
                                 (if ssm-dec?
                                   (string-append "ssmd:" (number->string ssm-sb) "|")
                                   "")))
            #t)
          #f)))))

(def (shutdown-kv-disk-store!)
  => :void
  (when *disk-store*
    (c-kont-disk-store-destroy *disk-store*)
    (set! *disk-store* #f)
    (set! *disk-root-dir* "")
    (set! *disk-engine-prefix* "")
    (set! *disk-ssm-decoupled?* #f)
    (set! *disk-tokens-per-block* 0))
  (void))

(def (%pvec->u32vector (pvec : :vector) (n : :fixnum))
  (let ((u32 (make-u32vector n 0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (let ((v (:- (vector-ref pvec i) :fixnum)))
          (u32vector-set! u32 i (if (fx>= v 0) v 0)))
        (lp (fx+ i 1))))
    u32))

(def (%full-domain-key (scope-key : :string))
  => :string
  (string-append *disk-engine-prefix* scope-key))

;; Persistent-pool True-SMP parallel Tier-3 block persist: derives the `n_full`
;; 32-byte Merkle chain keys once, then executes FIPS 180-4 SHA-256 + atomic
;; temp-file write + POSIX rename across disjoint `[lo, hi)` block ranges.
(def (smp-parallel-disk-persist-prefix! ds
                                        (seq : :foreign)
                                        (tok-u32 : :u32vector)
                                        (n-tokens : :fixnum)
                                        (dom-key : :string)
                                        (min-parallel : :fixnum := 4)
                                        (workers : :fixnum := 4))
  => :fixnum
  (let ((seq-blks (c-kont-seq-block-count seq)))
    (if (or (not ds) (fx<= n-tokens 0) (fx<= seq-blks 0))
      0
      (let* ((keys-u8 (make-u8vector (fx* seq-blks 32) 0))
             (n-full  (c-kont-disk-store-derive-chain-keys ds tok-u32 n-tokens dom-key keys-u8 seq-blks)))
        (if (fx<= n-full 0)
          0
          (let ((rc-s32 (make-s32vector n-full 0)))
            (if (and (fx>= n-full min-parallel) (fx> workers 1))
              (begin
                (fx-counter-add! *disk-smp-persist-waves* 1)
                (smp-pool-for-each-range!
                  (ensure-default-smp-pool! workers)
                  n-full
                  (lambda (_tid _sbuf lo hi)
                    (let lp ((b lo))
                      (when (fx< b hi)
                        (s32vector-set! rc-s32 b
                          (c-kont-disk-store-put-block-keyed ds seq b keys-u8 (fx* b 32)))
                        (lp (fx+ b 1)))))))
              (let lp ((b 0))
                (when (fx< b n-full)
                  (s32vector-set! rc-s32 b
                    (c-kont-disk-store-put-block-keyed ds seq b keys-u8 (fx* b 32)))
                  (lp (fx+ b 1)))))
            (let lp ((b 0) (written 0) (err? #f))
              (if (fx>= b n-full)
                (if err? -1 written)
                (let ((rc (s32vector-ref rc-s32 b)))
                  (lp (fx+ b 1)
                      (if (fx> rc 0) (fx+ written 1) written)
                      (or err? (fx< rc 0))))))))))))

;; Persistent-pool True-SMP parallel Tier-3 block hydrate: derives the `n_full`
;; 32-byte Merkle chain keys once, concurrently verifies `O_NOFOLLOW` + header +
;; FIPS 180-4 SHA-256 into disjoint `bids-s32[b]` slabs across `W` workers, then
;; assembles ONLY the contiguous verified prefix `[0..k-1]` and releases all
;; trailing speculative blocks `[k..n_full-1]` fail-closed with zero HBM leaks.
(def (smp-parallel-disk-hydrate-prefix! ds
                                        (arena : :foreign)
                                        (max-blocks : :fixnum)
                                        (tok-u32 : :u32vector)
                                        (n-tokens : :fixnum)
                                        (dom-key : :string)
                                        (min-parallel : :fixnum := 4)
                                        (workers : :fixnum := 4))
  (if (or (not ds) (fx<= n-tokens 0) (fx<= max-blocks 0))
    (values #f 0)
    (let* ((keys-u8 (make-u8vector (fx* max-blocks 32) 0))
           (n-full  (c-kont-disk-store-derive-chain-keys ds tok-u32 n-tokens dom-key keys-u8 max-blocks)))
      (if (fx<= n-full 0)
        (values #f 0)
        (let ((bids-s32 (make-s32vector n-full -1)))
          (if (and (fx>= n-full min-parallel) (fx> workers 1))
            (begin
              (fx-counter-add! *disk-smp-hydrate-waves* 1)
              (smp-pool-for-each-range!
                (ensure-default-smp-pool! workers)
                n-full
                (lambda (_tid _sbuf lo hi)
                  (let lp ((b lo))
                    (when (fx< b hi)
                      (s32vector-set! bids-s32 b
                        (c-kont-disk-store-load-block-keyed ds arena keys-u8 (fx* b 32)))
                      (lp (fx+ b 1)))))))
            (let lp ((b 0))
              (when (fx< b n-full)
                (s32vector-set! bids-s32 b
                  (c-kont-disk-store-load-block-keyed ds arena keys-u8 (fx* b 32)))
                (lp (fx+ b 1)))))
          (let ((seq (c-kont-seq-assemble-from-blocks arena max-blocks bids-s32 n-full)))
            (if seq
              (values seq (c-kont-seq-block-count seq))
              (values #f 0))))))))

(def (%persist-u32-with-optional-ssm! (seq : :foreign) (u32 : :u32vector)
                                      (lim : :fixnum) (dom : :string) (workers : :fixnum))
  => :fixnum
  (let ((n (smp-parallel-disk-persist-prefix! *disk-store* seq u32 lim dom 4 workers)))
    (if (fx< n 0)
      -1
      (if (and *disk-ssm-decoupled?*
               (fx> *disk-tokens-per-block* 0)
               (fx= (fxmodulo lim *disk-tokens-per-block*) 0))
        (let ((s (c-kont-disk-store-put-seq-prefix *disk-store* seq u32 lim dom)))
          (if (fx< s 0) -1 (fx+ n s)))
        n))))

(def (%hydrate-u32-with-optional-ssm! (arena : :foreign) (max-blocks : :fixnum)
                                      (u32 : :u32vector) (lim : :fixnum)
                                      (dom : :string) (workers : :fixnum))
  (if *disk-ssm-decoupled?*
    (let* ((out (make-u32vector 1 0))
           (seq (c-kont-disk-store-load-prefix *disk-store* arena max-blocks u32 lim dom out))
           (cnt (u32vector-ref out 0)))
      (if (and seq (fx> cnt 0))
        (values seq cnt)
        (values #f 0)))
    (smp-parallel-disk-hydrate-prefix! *disk-store* arena max-blocks u32 lim dom 4 workers)))

(def (kv-disk-persist-prefix! (seq : :foreign)
                              (pvec : :vector)
                              (n-tokens : :fixnum)
                              (scope-key : :string))
  => :fixnum
  (if (or (not *disk-store*) (fx<= n-tokens 0))
    0
    (let* ((lim (fxmin n-tokens (vector-length pvec)))
           (u32 (%pvec->u32vector pvec lim))
           (dom (%full-domain-key scope-key))
           (n   (%persist-u32-with-optional-ssm! seq u32 lim dom 4)))
      (when (fx>= n 0)
        (atomic-fxbox-fetch-add! *disk-persist-calls* 1 (memory-order relaxed)))
      (if (fx> n 0) n 0))))

(def (kv-disk-restore-prefix! (arena : :foreign)
                              (max-blocks : :fixnum)
                              (pvec : :vector)
                              (n-tokens : :fixnum)
                              (scope-key : :string))
  ;; Keep at least 1 trailing prompt token un-cached so final-step logits execute.
  (let ((eff-n (fxmin (fxmax 0 (fx- n-tokens 1)) (vector-length pvec))))
    (if (or (not *disk-store*) (fx<= eff-n 0))
      (values #f 0 0.0)
      (let* ((t0 (now-s))
             (u32 (%pvec->u32vector pvec eff-n))
             (dom (%full-domain-key scope-key)))
        (let-values (((seq loaded)
                      (%hydrate-u32-with-optional-ssm! arena max-blocks u32 eff-n dom 4)))
          (let ((ms (* (- (now-s) t0) 1000.0)))
            (if (and seq (fx> loaded 0))
              (begin
                (atomic-fxbox-fetch-add! *disk-restore-hits* 1 (memory-order relaxed))
                (set! *disk-restore-ms* (+ *disk-restore-ms* ms))
                (values seq loaded ms))
              (values #f 0 ms))))))))

;; AOT Tier-3 SHA-256 KV-Cartridge Spine Pin (Charter Bench 2 / SGLang #53151):
;; persists ALL `floor(n-spine-tokens / tpb)` full immutable Stratum-0/1 Spine
;; blocks (plus matching `.kssm` snapshot on decoupled SSM pools) under a
;; 4-tuple scope-fenced domain key via True-SMP parallel SHA-256 persistence.
(def (kv-disk-pin-cartridge! (seq : :foreign)
                             (tok-u32 : :u32vector)
                             (n-spine-tokens : :fixnum)
                             (scope-key : :string)
                             (workers : :fixnum := 4))
  => :fixnum
  (if (or (not *disk-store*) (fx<= n-spine-tokens 0))
    0
    (let* ((lim (fxmin n-spine-tokens (u32vector-length tok-u32)))
           (dom (%full-domain-key scope-key))
           (n   (%persist-u32-with-optional-ssm! seq tok-u32 lim dom workers)))
      (when (fx>= n 0)
        (atomic-fxbox-fetch-add! *disk-persist-calls* 1 (memory-order relaxed)))
      (if (fx> n 0) n 0))))

;; AOT Tier-3 SHA-256 KV-Cartridge Cold-Restart Spine Hydration (Charter Bench 2):
;; hydrates ALL `floor(n-spine-tokens / tpb)` full Spine blocks (plus verified
;; `.kssm` snapshot on decoupled SSM pools) directly into a fresh arena with
;; FIPS 180-4 SHA-256 integrity verification and zero last-block drop.
(def (kv-disk-hydrate-cartridge! (arena : :foreign)
                                 (max-blocks : :fixnum)
                                 (tok-u32 : :u32vector)
                                 (n-spine-tokens : :fixnum)
                                 (scope-key : :string)
                                 (workers : :fixnum := 4))
  (let ((lim (fxmin n-spine-tokens (u32vector-length tok-u32))))
    (if (or (not *disk-store*) (fx<= lim 0))
      (values #f 0 0.0)
      (let* ((t0  (now-s))
             (dom (%full-domain-key scope-key)))
        (let-values (((seq loaded)
                      (%hydrate-u32-with-optional-ssm! arena max-blocks tok-u32 lim dom workers)))
          (let ((ms (* (- (now-s) t0) 1000.0)))
            (if (and seq (fx> loaded 0))
              (begin
                (atomic-fxbox-fetch-add! *disk-restore-hits* 1 (memory-order relaxed))
                (set! *disk-restore-ms* (+ *disk-restore-ms* ms))
                (values seq loaded ms))
              (values #f 0 ms))))))))

(def (kv-disk-store-metrics)
  (let ((ds *disk-store*))
    (if (not ds)
      (hash ("enabled" #f)
            ("ssm_decoupled_cartridge" #f)
            ("used_bytes" 0)
            ("max_bytes" 0)
            ("entries" 0)
            ("put_blocks" 0)
            ("hit_blocks" 0)
            ("miss_lookups" 0)
            ("dedup_skips" 0)
            ("evictions" 0)
            ("corrupt_rejects" 0)
            ("restore_hits" 0)
            ("persist_calls" 0)
            ("cartridge_hits" 0)
            ("cartridge_tokens" 0)
            ("cartridge_persists" 0)
            ("smp_persist_waves" 0)
            ("smp_hydrate_waves" 0)
            ("restore_ms_total" 0.0))
      (hash ("enabled" #t)
            ("ssm_decoupled_cartridge" *disk-ssm-decoupled?*)
            ("used_bytes" (c-kont-disk-store-used-bytes ds))
            ("max_bytes" (c-kont-disk-store-max-bytes ds))
            ("entries" (c-kont-disk-store-entry-count ds))
            ("put_blocks" (c-kont-disk-store-put-blocks ds))
            ("hit_blocks" (c-kont-disk-store-hit-blocks ds))
            ("miss_lookups" (c-kont-disk-store-miss-lookups ds))
            ("dedup_skips" (c-kont-disk-store-dedup-skips ds))
            ("evictions" (c-kont-disk-store-evictions ds))
            ("corrupt_rejects" (c-kont-disk-store-corrupt-rejects ds))
            ("restore_hits" (atomic-fxbox-ref *disk-restore-hits* (memory-order acquire)))
            ("persist_calls" (atomic-fxbox-ref *disk-persist-calls* (memory-order acquire)))
            ("cartridge_hits" (atomic-fxbox-ref *disk-cartridge-hits* (memory-order acquire)))
            ("cartridge_tokens" (atomic-fxbox-ref *disk-cartridge-tokens* (memory-order acquire)))
            ("cartridge_persists" (atomic-fxbox-ref *disk-cartridge-persists* (memory-order acquire)))
            ("smp_persist_waves" (smp-disk-persist-waves-count))
            ("smp_hydrate_waves" (smp-disk-hydrate-waves-count))
            ("restore_ms_total" *disk-restore-ms*)))))
