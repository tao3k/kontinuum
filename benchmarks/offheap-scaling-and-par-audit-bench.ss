;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Core Parallel `Audit0ULP` (`H5b-par`), Off-Heap TCP Lane Scaling
;;; (`H8`: K=1,2,4,8), & 1-RTT Lane-0 `HKDF-SHA256` Handshake Benchmark
;;; (`benchmarks/offheap-scaling-and-par-audit-bench.ss`).

(import :std/net/address
        :std/os/pid
        :std/string/utf8
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-session/session)

(def %pass (string->utf8 "kont-oh-scale-pass"))
(def (now-s) (exact->inexact (time->seconds (current-time))))
(def (gc-count) (inexact->exact (f64vector-ref (##process-statistics) 6)))
(def (fmt1 x) (number->string (/ (round (* x 10.0)) 10.0)))
(def (al xs k (d 0)) (let ((p (assq k xs))) (if p (cdr p) d)))

(def (bench-h5b-par-audit-64mb!)
  (let* ((nb 1) (bsz 256) (ns (fx* nb bsz)) (ssz 262144) ;; 256 x 256 KiB = 64 MiB single batch!
         (tgb (/ (exact->inexact (fx* ns ssz)) 1073741824.0))
         (p (string-append "/tmp/kont-par-bench-" (number->string (getpid)) ".ring"))
         (r (open-shm-slab-ring! p region-id: 5 n-slots: ns slot-bytes: ssz create?: #t))
         (u64 (make-u64vector (fx* bsz 4))))
    (dynamic-wind void
      (lambda ()
        ;; Warmup pages & lazy persistent pthread pool (8 workers)
        (shm-ring-fill-seal-batch-par! r bsz #x10 ssz audit-0ulp?: #t workers: 8 out-u64: u64)
        (shm-ring-consume-batch-par! r (vector 5 0 bsz u64) audit-0ulp?: #t auto-recycle?: #t workers: 8)
        (let ((base-gb #f))
          (for-each
            (lambda (nw)
              (let ((g0 (gc-count)) (t0 (now-s)))
                (shm-ring-fill-seal-batch-par! r bsz #x20 ssz stream-id: 1 audit-0ulp?: #t workers: nw out-u64: u64)
                (let ((ok (shm-ring-consume-batch-par! r (vector 5 1 bsz u64) audit-0ulp?: #t auto-recycle?: #t workers: nw))
                      (dt (max 1e-6 (- (now-s) t0)))
                      (gc (- (gc-count) g0)))
                  (let ((gbs (/ tgb dt)))
                    (unless base-gb (set! base-gb gbs))
                    (displayln "BENCH_H5B_PAR_AUDIT_64MB | workers=" nw
                               " e2e_ms=" (fmt1 (* dt 1000.0))
                               " e2e_gb_s=" (fmt1 gbs)
                               " eff_3pass_gb_s=" (fmt1 (* 3.0 gbs))
                               " speedup_x=" (fmt1 (/ gbs base-gb))
                               " ok=" ok " gc=" gc " pins=" (al (shm-ring-stats r) 'total-pins -1))))))
            '(1 2 4 8))))
      (lambda () (close-shm-slab-ring! r unlink?: #t)))))

(def (bench-h8-lane-scaling-64mb!)
  (let* ((nb 4) (bsz 64) (ns (fx* nb bsz)) (ssz 262144)
         (tgb (/ (exact->inexact (fx* ns ssz)) 1073741824.0))
         (sp (string-append "/tmp/kont-sc-s-" (number->string (getpid)) ".ring"))
         (dp (string-append "/tmp/kont-sc-d-" (number->string (getpid)) ".ring"))
         (sr (open-shm-slab-ring! sp region-id: 95 n-slots: ns slot-bytes: ssz create?: #t))
         (dr (open-shm-slab-ring! dp region-id: 96 n-slots: ns slot-bytes: ssz create?: #t))
         (key (offheap-random-bytes 32))
         (recs (vector-map (lambda (_) (make-u64vector (fx* bsz 4))) (make-vector nb #f))))
    (def (run-mode nl aead? aud?)
      (let ((srv (open-offheap-data-server! dr lanes: nl key32: key
                                            require-aead?: aead? require-0ulp?: aud? auto-recycle-rx?: #t))
            (cli #f))
        (dynamic-wind void
          (lambda ()
            (set! cli (connect-offheap-data-client! sr (offheap-server-ports srv) key32: key
                                                    use-aead?: aead? compute-0ulp?: aud?))
            (do ((b 0 (fx+ b 1))) ((fx= b nb))
              (shm-ring-acquire-seal-raw-batch! sr bsz ssz stream-id: 1
                base-block-idx: (fx* b bsz) audit-0ulp?: aud? out-u64: (vector-ref recs b)))
            (let ((g0 (gc-count)) (t0 (now-s)))
              (do ((b 0 (fx+ b 1))) ((fx= b nb))
                (offheap-client-send-batch! cli bsz (vector-ref recs b) stream-id: 1 auto-recycle?: #t))
              (offheap-client-flush! cli timeout-ms: 15000)
              (offheap-server-wait-recv! srv ns timeout-ms: 15000)
              (values (max 1e-6 (- (now-s) t0)) (- (gc-count) g0) (offheap-server-stats srv))))
          (lambda ()
            (when cli (with-catch void (lambda () (close-offheap-data-client! cli))))
            (with-catch void (lambda () (close-offheap-data-server! srv)))))))
    (dynamic-wind void
      (lambda ()
        (do ((b 0 (fx+ b 1))) ((fx= b nb))
          (shm-ring-fill-seal-batch-par! sr bsz #x33 ssz audit-0ulp?: #f workers: 4 out-u64: (vector-ref recs b))
          (shm-ring-fill-seal-batch-par! dr bsz #x00 ssz audit-0ulp?: #f workers: 4 out-u64: (vector-ref recs b)))
        (shm-ring-reclaim-unpinned! sr) (shm-ring-reclaim-unpinned! dr)
        (for-each
          (lambda (nl)
            (let-values (((d0 g0 s0) (run-mode nl #t #t))
                         ((de ge se) (run-mode nl #t #f))
                         ((drw grw srw) (run-mode nl #f #f)))
              (displayln "BENCH_H8_LANE_SCALING_64MB | lanes=" nl
                         " aead_0ulp_ms=" (fmt1 (* d0 1000.0)) " aead_0ulp_gb_s=" (fmt1 (/ tgb d0))
                         " aead_ms=" (fmt1 (* de 1000.0)) " aead_gb_s=" (fmt1 (/ tgb de))
                         " raw_ms=" (fmt1 (* drw 1000.0)) " raw_gb_s=" (fmt1 (/ tgb drw))
                         " gc=" (+ g0 ge grw)
                         " ok=" (and (= (al s0 'recv-slabs 0) ns) (= (al se 'recv-slabs 0) ns) (= (al srw 'recv-slabs 0) ns))
                         " pins=" (+ (al (shm-ring-stats sr) 'total-pins -1) (al (shm-ring-stats dr) 'total-pins -1)))))
          '(1 2 4 8)))
      (lambda ()
        (close-shm-slab-ring! sr unlink?: #t)
        (close-shm-slab-ring! dr unlink?: #t)))))

(def (bench-h8b-hkdf-handshake!)
  (let* ((expire (+ (current-time-seconds) 3600))
         (rks (make-memory-keystore %pass)) (rdid (Keystore-generate-key! rks))
         (rcap (open-capability-context ":memory:" rks))
         (sec (offheap-random-bytes 32))
         (sp (string-append "/tmp/kont-hs-s-" (number->string (getpid)) ".ring"))
         (dp (string-append "/tmp/kont-hs-d-" (number->string (getpid)) ".ring"))
         (sr (open-shm-slab-ring! sp region-id: 97 n-slots: 8 slot-bytes: 4096 create?: #t))
         (dr (open-shm-slab-ring! dp region-id: 98 n-slots: 8 slot-bytes: 4096 create?: #t))
         (mk (lambda ()
               (let* ((ks (make-memory-keystore %pass)) (did (Keystore-generate-key! ks))
                      (cap (open-capability-context ":memory:" ks)))
                 (CapabilityContext-add-root! cap rdid)
                 (CapabilityContext-add-output-anchor!
                   cap (CapabilityContext-grant! rcap DELEGATE rdid did "/" expire))
                 (values did (open-ensemble-actor-host did cap))))))
    (let-values (((_cd ch) (mk)) ((wd wh) (mk)))
      (let ((acc #f) (sess #f))
        (dynamic-wind void
          (lambda ()
            (let ((wa (ensemble-host-listen! wh (InetAddress localhost4 0))))
              (set! acc (spawn-offheap-session-acceptor! wh dr sec actor-name: "hs/oh" max-lanes: 8))
              (ensemble-host-connect! ch wd (list wa))
              (let ((t0 (now-s)))
                (set! sess (offheap-negotiate-peer-session! ch wd sr sec actor-name: "hs/oh" lanes: 4))
                (let ((dt1 (* (- (now-s) t0) 1000.0))
                      (t1 (now-s)))
                  (offheap-session-rekey! sess 2)
                  (let ((dt2 (* (- (now-s) t1) 1000.0)))
                    (displayln "BENCH_H8B_HKDF_HANDSHAKE | lanes=4 initial_ms=" (fmt1 dt1)
                               " rekey_ms=" (fmt1 dt2)
                               " hkdf_kat=" (if (offheap-hkdf-selftest?) 1 0)))))))
          (lambda ()
            (when sess (with-catch void (lambda () (close-offheap-peer-session! sess))))
            (when acc (with-catch void (lambda () (stop-offheap-session-acceptor! acc))))
            (with-catch void (lambda () (ensemble-host-close! ch)))
            (with-catch void (lambda () (ensemble-host-close! wh)))
            (close-shm-slab-ring! sr unlink?: #t)
            (close-shm-slab-ring! dr unlink?: #t)))))))

(def (main . _args)
  (bench-h5b-par-audit-64mb!)
  (bench-h8-lane-scaling-64mb!)
  (bench-h8b-hkdf-handshake!)
  (displayln "OFFHEAP_SCALING_BENCH_OK"))
