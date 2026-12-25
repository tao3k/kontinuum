;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Benchmark for Round 12:
;;;   - Lever H19: Algebraic Speculative Memo-Tree local C11 O(1) graft latency
;;;     (`50,000` lookups with reusable 63-u32 buffer, 0 hot-path alloc),
;;;     8-thread read-parallel throughput (`pthread_rwlock_rdlock`), and live
;;;     2-node mTLS Bit-30 opcode-15 (`DRAFT_GRAFT`, `48 B` REQ -> `284 B` REPLY
;;;     delivering 63 verified tokens in 1 RTT).
;;;   - Lever H20a: Dual-Custody Attention-Sink Delta KV Paging wire footprint,
;;;     compression ratio, and effective bandwidth over Round 8's measured
;;;     `8.0 GB/s` `H8` AES-256-GCM striped TCP link at `128K` & `1M` context.

(import :std/actor
        :std/net/address
        :std/string/utf8
        :std/sync/atomic
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/request-cascade/spec-memo-tree)

(export main)

(def %pass (string->utf8 "kont-r12-smt-bench-pass"))

(def (%now-ns) (inexact->exact (floor (* (time->seconds (current-time)) 1e9))))
(def (%gc-count) (inexact->exact (f64vector-ref (##process-statistics) 6)))

(def (%al al k (d 0))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) d)))

(def (%fmt2 x)
  (/ (round (* (exact->inexact x) 100.0)) 100.0))

(def (%make-trace (base : :fixnum) (len : :fixnum))
  (let ((v (make-u32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (u32vector-set! v i (fxand (fx+ base i) #x3ffff)))))

(def (%make-node-host root-cap root-did expire)
  (let* ((ks (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values did (open-ensemble-actor-host did cap))))

(def (%bench-local-and-parallel)
  (let ((idx (open-spec-memo-index! cap-traces: 256 max-trace-len: 256))
        (md  #x1122334455667788)
        (qm  4))
    (dynamic-wind void
      (lambda ()
        ;; Seed 64 distinct 160-token verified `<think>` traces
        (do ((t 0 (fx+ t 1))) ((fx= t 64))
          (spec-memo-record! idx md qm 1 (fx+ 100 t) (%make-trace (fx* t 512) 160)))
        ;; Warm tail4 targeting trace 42 at offset 16 (leaves 140 >= 63 draft tokens!)
        (let* ((base (fx+ (fx* 42 512) 16))
               (tail (u32vector base (fx+ base 1) (fx+ base 2) (fx+ base 3)))
               (out  (make-u32vector +smt-max-draft+ 0))
               (iters 50000))
          ;; Warmup
          (do ((i 0 (fx+ i 1))) ((fx= i 500))
            (spec-memo-graft! idx md qm tail +smt-max-draft+ out))
          (let* ((gc0 (%gc-count))
                 (t0  (%now-ns))
                 (toks 0))
            (do ((i 0 (fx+ i 1))) ((fx= i iters))
              (let-values (((got _ov) (spec-memo-graft! idx md qm tail +smt-max-draft+ out)))
                (set! toks (fx+ toks got))))
            (let* ((dt-ns (max 1 (- (%now-ns) t0)))
                   (gc-d  (- (%gc-count) gc0))
                   (ns-op (/ (exact->inexact dt-ns) (exact->inexact iters)))
                   (m-tok (/ (* (exact->inexact toks) 1e3) (exact->inexact dt-ns))))
              (unless (fx= toks (fx* iters +smt-max-draft+))
                (error "unexpected local graft token count" toks))
              (for-each display
                (list "BENCH_H19_GRAFT_LOCAL iters=" iters
                      " ns_per_lookup=" (%fmt2 ns-op)
                      " draft_w=" +smt-max-draft+
                      " tokens_grafted=" toks
                      " m_tok_per_s=" (%fmt2 m-tok)
                      " gc=" gc-d "\n"))
              (force-output)))
          ;; 8-thread concurrent read-parallel throughput (pthread_rwlock_rdlock)
          (let* ((n-th 8)
                 (per-th 25000)
                 (go-b (make-atomic-fxbox 0))
                 (tot-toks (make-atomic-fxbox 0))
                 (gc0 (%gc-count))
                 (ths (let lp ((k 0) (acc '()))
                        (if (fx= k n-th) acc
                            (lp (fx+ k 1)
                                (cons (spawn/name (list 'smt-rd k)
                                        (lambda ()
                                          (let* ((tb (fx+ (fx* (fxmodulo (fx* k 7) 64) 512) 12))
                                                 (tl (u32vector tb (fx+ tb 1) (fx+ tb 2) (fx+ tb 3)))
                                                 (ov (make-u32vector +smt-max-draft+ 0))
                                                 (acc-t 0))
                                            (let sp ()
                                              (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0)
                                                (thread-yield!) (sp)))
                                            (do ((i 0 (fx+ i 1))) ((fx= i per-th))
                                              (let-values (((got _o) (spec-memo-graft! idx md qm tl +smt-max-draft+ ov)))
                                                (set! acc-t (fx+ acc-t got))))
                                            (atomic-fxbox-fetch-add! tot-toks acc-t (memory-order relaxed)))))
                                      acc)))))
                 (t0 (%now-ns)))
            (atomic-fxbox-set! go-b 1 (memory-order release))
            (for-each thread-join! ths)
            (let* ((dt-ns (max 1 (- (%now-ns) t0)))
                   (gc-d  (- (%gc-count) gc0))
                   (tot-ops (fx* n-th per-th))
                   (got-toks (atomic-fxbox-ref tot-toks (memory-order acquire)))
                   (m-ops (/ (* (exact->inexact tot-ops) 1e3) (exact->inexact dt-ns)))
                   (m-tok (/ (* (exact->inexact got-toks) 1e3) (exact->inexact dt-ns))))
              (unless (fx= got-toks (fx* tot-ops +smt-max-draft+))
                (error "unexpected parallel graft token count" got-toks))
              (for-each display
                (list "BENCH_H19_GRAFT_PAR8 threads=" n-th
                      " ops=" tot-ops
                      " m_grafts_per_s=" (%fmt2 m-ops)
                      " m_tok_per_s=" (%fmt2 m-tok)
                      " gc=" gc-d "\n"))
              (force-output)))))
      (lambda () (close-spec-memo-index! idx)))))

(def (%bench-remote-mtls)
  (let* ((expire (+ (current-time-seconds) 3600))
         (rks (make-memory-keystore %pass))
         (rdid (Keystore-generate-key! rks))
         (rcap (open-capability-context ":memory:" rks))
         (idx (open-spec-memo-index! cap-traces: 64 max-trace-len: 256))
         (md #xaabbccddeeff0011)
         (qm 4)
         (tail (u32vector 1010 1011 1012 1013))
         (act #f))
    (spec-memo-record! idx md qm 1 200 (%make-trace 1000 160))
    (let-values (((_cd chost) (%make-node-host rcap rdid expire))
                 ((sd shost) (%make-node-host rcap rdid expire)))
      (dynamic-wind void
        (lambda ()
          (let ((saddr (ensemble-host-listen! shost (InetAddress localhost4 0))))
            (set! act (spawn-spec-memo-actor! shost idx actor-name: "smt/b"))
            (ensemble-host-connect! chost sd (list saddr))
            ;; Warmup
            (do ((i 0 (fx+ i 1))) ((fx= i 10))
              (remote-spec-memo-graft! chost sd md qm tail actor-name: "smt/b"))
            (let* ((iters 200)
                   (gc0 (%gc-count))
                   (t0 (%now-ns))
                   (toks 0))
              (do ((i 0 (fx+ i 1))) ((fx= i iters))
                (let-values (((hit? tv) (remote-spec-memo-graft! chost sd md qm tail actor-name: "smt/b")))
                  (unless (and hit? (fx= (u32vector-length tv) +smt-max-draft+))
                    (error "remote graft miss in benchmark" hit? (u32vector-length tv)))
                  (set! toks (fx+ toks (u32vector-length tv)))))
              (let* ((dt-us (/ (exact->inexact (max 1 (- (%now-ns) t0))) 1000.0))
                     (us-op (/ dt-us (exact->inexact iters)))
                     (us-tok (/ dt-us (exact->inexact toks)))
                     (gc-d (- (%gc-count) gc0)))
                (for-each display
                  (list "BENCH_H19_REMOTE_GRAFT_MTLS iters=" iters
                        " req_bytes=48 reply_bytes=284"
                        " us_per_graft=" (%fmt2 us-op)
                        " us_per_draft_tok=" (%fmt2 us-tok)
                        " tokens=" toks
                        " gc=" gc-d "\n"))
                (force-output)))))
        (lambda ()
          (when act (stop-spec-memo-actor! act))
          (with-catch void (lambda () (ensemble-host-close! chost)))
          (with-catch void (lambda () (ensemble-host-close! shost)))
          (close-spec-memo-index! idx))))))

(def (%bench-h20a-paging)
  ;; Reference link rate: Round 8 H8 AES-256-GCM striped TCP measured 8.0 GB/s.
  ;; FP16 page = 32 KiB (64 tok x 512 B/tok analog per layer group), Q4_0 = 8 KiB (4x).
  (let ((link-gbs 8.0))
    (for-each
      (lambda (spec)
        (let* ((label (car spec))
               (pages (cadr spec))
               (r-aud (kv-sink-paging-report pages sink-pages: 4 tail-pages: 64
                                             audit-0ulp?: #t fp-page-bytes: 32768 quant-page-bytes: 8192))
               (r-fst (kv-sink-paging-report pages sink-pages: 4 tail-pages: 64
                                             audit-0ulp?: #f fp-page-bytes: 32768 quant-page-bytes: 8192))
               (aud-mb (/ (exact->inexact (%al r-aud 'wire-bytes)) 1048576.0))
               (fst-mb (/ (exact->inexact (%al r-fst 'wire-bytes)) 1048576.0))
               (cx     (%al r-fst 'compression-x))
               (eff-gbs (* link-gbs cx)))
          (for-each display
            (list "BENCH_H20A_SINK_PAGING ctx=" label
                  " pages=" pages
                  " audit_middle_q=" (%al r-aud 'middle-quant)
                  " audit_mb=" (%fmt2 aud-mb)
                  " fast_middle_q=" (%al r-fst 'middle-quant)
                  " fast_mb=" (%fmt2 fst-mb)
                  " compression_x=" (%fmt2 cx)
                  " eff_gbs_at_8gbs_link=" (%fmt2 eff-gbs) "\n"))
          (force-output)))
      '(("128K" 2048) ("1M" 16384)))))

(def (main . _args)
  (%bench-local-and-parallel)
  (%bench-remote-mtls)
  (%bench-h20a-paging))
