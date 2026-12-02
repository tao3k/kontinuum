;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-3 Content-Addressed Persistent NVMe/Disk KV Prefix Store Bridge
;;; (`server/kv-disk-store.ss`, ADR-0017; Quint Spec #25; Lean Thms 83--86).
;;; Wraps `csrc/core/arena_disk.c` with model/backend/dtype-fenced domain keys,
;;; strictly typed u32 token marshalling, and atomic metrics counters.

(import :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/serve-types)

(export configure-kv-disk-store!
        shutdown-kv-disk-store!
        kv-disk-store-enabled?
        kv-disk-persist-prefix!
        kv-disk-restore-prefix!
        kv-disk-store-metrics
        reset-kv-disk-store-stats!)

(def *disk-store*         #f)
(def *disk-root-dir*      "")
(def *disk-engine-prefix* "")
(def *disk-restore-hits*  (make-atomic-fxbox 0))
(def *disk-persist-calls* (make-atomic-fxbox 0))
(def *disk-restore-ms*    0.0)

(def (reset-kv-disk-store-stats!)
  => :void
  (atomic-fxbox-set! *disk-restore-hits* 0 (memory-order release))
  (atomic-fxbox-set! *disk-persist-calls* 0 (memory-order release))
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
      (let* ((kv-dt (c-kont-model-kv-dtype s.model))
             (sk    (c-kont-model-state-kind s.model))
             (max-b (* (max 1 max-mb) 1048576))
             (ds    (c-kont-disk-store-create
                      root-dir max-b s.bytes-per-block s.tokens-per-block
                      kv-dt sk (if do-fsync? 1 0))))
        (if ds
          (begin
            (set! *disk-store* ds)
            (set! *disk-root-dir* root-dir)
            (set! *disk-engine-prefix*
                  (string-append s.model-name "|"
                                 (c-kont-engine-backend-name s.engine) "|"
                                 (c-kont-dtype-name (c-kont-model-weight-dtype s.model)) "|"
                                 (c-kont-dtype-name kv-dt) "|"
                                 s.linear-mode "|"
                                 (if s.linear-0ulp? "0ulp" "non0ulp") "|"))
            #t)
          #f)))))

(def (shutdown-kv-disk-store!)
  => :void
  (when *disk-store*
    (c-kont-disk-store-destroy *disk-store*)
    (set! *disk-store* #f)
    (set! *disk-root-dir* "")
    (set! *disk-engine-prefix* ""))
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
           (n   (c-kont-disk-store-put-seq-prefix *disk-store* seq u32 lim dom)))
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
             (out (make-u32vector 1 0))
             (dom (%full-domain-key scope-key))
             (seq (c-kont-disk-store-load-prefix *disk-store* arena max-blocks u32 eff-n dom out))
             (loaded (u32vector-ref out 0))
             (ms (* (- (now-s) t0) 1000.0)))
        (if (and seq (fx> loaded 0))
          (begin
            (atomic-fxbox-fetch-add! *disk-restore-hits* 1 (memory-order relaxed))
            (set! *disk-restore-ms* (+ *disk-restore-ms* ms))
            (values seq loaded ms))
          (values #f 0 ms))))))

(def (kv-disk-store-metrics)
  (let ((ds *disk-store*))
    (if (not ds)
      (hash ("enabled" #f)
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
            ("restore_ms_total" 0.0))
      (hash ("enabled" #t)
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
            ("restore_ms_total" *disk-restore-ms*)))))
