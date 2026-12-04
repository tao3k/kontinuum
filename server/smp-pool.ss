;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Persistent Zero-Allocation Gambit-SMP Worker Pool (ADR-0043).
;;;
;;; Eliminates per-wave `:std/sync/nursery` thread creation overhead (~25 us)
;;; and per-request scratch buffer allocation (which caused occasional STW GC
;;; tail spikes under ephemeral nursery dispatch in ADR-0042):
;;;   1. Spawns `W - 1` persistent OS worker threads ONCE at pool creation,
;;;      backed by M16 lazy-sync zero-`dynamic-wind` `:std/sync/channel`
;;;      (via `:tao3k/kontinuum/runtime/concurrency/nursery`).
;;;   2. Pre-allocates one private `s32vector` scratch buffer per worker
;;;      (`tid = 0 .. W - 1`) — ZERO per-request heap allocation in hot loops.
;;;   3. Executes slice `0` (`[0, chunk)`) inline on the caller thread so no
;;;      OS core sits idle while dispatching `W - 1` workers in parallel.
;;;   4. Enforces monotone `epoch` verification on every completion token and
;;;      fail-closed rejection after idempotent `smp-worker-pool-close!`.
;;;
;;; Zero `:clan/poo` dependency: compiles cleanly into BOTH Yuanxu tests and
;;; AOT True-SMP `dev/build-smp-serve.ss`.

(import :tao3k/kontinuum/runtime/concurrency/nursery
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-verify)

(export (struct-out smp-worker-pool)
        create-smp-worker-pool
        smp-worker-pool-close!
        smp-pool-for-each-range!
        smp-pool-map-vector!
        smp-pool-stage-spec-drafts!
        smp-pool-hash-prefix-blocks!
        ensure-default-smp-pool!
        shutdown-default-smp-pool!)

(defstruct smp-worker-pool
  ((workers      :- :fixnum)
   (scratch-cap  :- :fixnum)
   (req-chs      :- :vector)
   (done-ch      :- :t)
   (threads      :- :vector)
   (scratch-bufs :- :vector)
   (work-msgs    :- :vector)
   (dispatch-mu  :- :t)
   (epoch        :- :fixnum)
   (closed?      :- :boolean))
  final: #t)

;; Spawn a persistent Gambit-SMP worker pool with `workers >= 1` total lanes
;; (lane 0 runs inline on the caller thread; lanes `1 .. workers-1` run on
;; persistent background OS threads receiving reusable work-packet vectors).
(def (create-smp-worker-pool (workers : :fixnum) (scratch-cap : :fixnum := 16))
  => smp-worker-pool
  (let* ((w (if (fx< workers 1) 1 workers))
         (cap (if (fx< scratch-cap 16) 16 scratch-cap))
         (bg (fx- w 1))
         (req-chs (make-vector bg #f))
         (done-ch (make-msg-channel (fxmax 8 (fx* w 2))))
         (threads (make-vector bg #f))
         (scratch-bufs (make-vector w #f))
         (work-msgs (make-vector bg #f))
         (dispatch-mu (make-mutex 'kont-smp-pool-dispatch)))
    (let slp ((i 0))
      (when (fx< i w)
        (vector-set! scratch-bufs i (make-s32vector cap 0))
        (slp (fx+ i 1))))
    (let blp ((k 0))
      (when (fx< k bg)
        (let* ((tid (fx+ k 1))
               (rch (make-msg-channel 4))
               (sbuf (vector-ref scratch-bufs tid))
               (msg (make-vector 4 #f))
               (th (make-thread
                    (lambda ()
                      (let loop ()
                        (let ((pkt (msg-channel-get rch)))
                          (when (vector? pkt)
                            (let ((ep (vector-ref pkt 0))
                                  (fn (vector-ref pkt 1))
                                  (lo (vector-ref pkt 2))
                                  (hi (vector-ref pkt 3)))
                              (with-catch
                                (lambda (err)
                                  (msg-channel-put done-ch (cons ep err)))
                                (lambda ()
                                  (fn tid sbuf lo hi)
                                  (msg-channel-put done-ch ep))))
                            (loop)))))
                    'kont-smp-pool-worker)))
          (vector-set! req-chs k rch)
          (vector-set! work-msgs k msg)
          (vector-set! threads k th)
          (thread-start! th))
        (blp (fx+ k 1))))
    (make-smp-worker-pool w cap req-chs done-ch threads scratch-bufs work-msgs dispatch-mu 0 #f)))

;; Idempotent clean shutdown serialized under `dispatch-mu`: drains any
;; in-flight wave, signals every background worker, joins all threads, and
;; closes every channel so zero OS threads leak.
(def (smp-worker-pool-close! (pool : smp-worker-pool)) => :void
  (using (p pool :- smp-worker-pool)
    (mutex-lock! p.dispatch-mu)
    (with-catch
      (lambda (e)
        (mutex-unlock! p.dispatch-mu)
        (raise e))
      (lambda ()
        (unless p.closed?
          (set! p.closed? #t)
          (let ((bg (vector-length p.req-chs)))
            (let slp ((k 0))
              (when (fx< k bg)
                (msg-channel-put (vector-ref p.req-chs k) 'shutdown)
                (slp (fx+ k 1))))
            (let jlp ((k 0))
              (when (fx< k bg)
                (with-catch (lambda (_e) (void))
                  (lambda () (thread-join! (vector-ref p.threads k))))
                (msg-channel-close (vector-ref p.req-chs k))
                (jlp (fx+ k 1))))
            (msg-channel-close p.done-ch)))
        (mutex-unlock! p.dispatch-mu)
        (void)))))

;; Execute `(worker-fn tid scratch-buf lo hi)` across static disjoint slices
;; covering `[0, n)`. Serialized across concurrent callers via `dispatch-mu`
;; (ADR-0044) while reusing pre-allocated per-worker packet vectors and
;; scratch buffers (zero thread spawn and zero per-wave heap allocation).
(def (smp-pool-for-each-range! (pool : smp-worker-pool)
                               (n : :fixnum)
                               (worker-fn : :procedure))
  => :fixnum
  (using (p pool :- smp-worker-pool)
    (mutex-lock! p.dispatch-mu)
    (with-catch
      (lambda (e)
        (mutex-unlock! p.dispatch-mu)
        (raise e))
      (lambda ()
        (when p.closed?
          (error "smp-worker-pool is closed"))
        (let ((lanes
               (if (fx<= n 0)
                 0
                 (let* ((w p.workers)
                        (eff-w (if (fx< n w) n w)))
                   (if (fx<= eff-w 1)
                     (begin
                       (set! p.epoch (fx+ p.epoch 1))
                       (worker-fn 0 (vector-ref p.scratch-bufs 0) 0 n)
                       1)
                     (let* ((ep (fx+ p.epoch 1))
                            (chunk (fxquotient (fx+ n (fx- eff-w 1)) eff-w))
                            (dispatched 0)
                            (lane0-err #f)
                            (worker-err #f))
                       (set! p.epoch ep)
                       ;; Dispatch background lanes `1 .. eff-w - 1` using reusable packet vectors.
                       (let dlp ((tid 1))
                         (when (fx< tid eff-w)
                           (let* ((lo (fx* tid chunk))
                                  (hi-raw (fx+ lo chunk))
                                  (hi (if (fx< hi-raw n) hi-raw n)))
                             (when (fx< lo hi)
                               (let ((pkt (vector-ref p.work-msgs (fx- tid 1))))
                                 (vector-set! pkt 0 ep)
                                 (vector-set! pkt 1 worker-fn)
                                 (vector-set! pkt 2 lo)
                                 (vector-set! pkt 3 hi)
                                 (msg-channel-put (vector-ref p.req-chs (fx- tid 1)) pkt)
                                 (set! dispatched (fx+ dispatched 1)))))
                           (dlp (fx+ tid 1))))
                       ;; Run lane 0 inline on caller thread while background P-cores work.
                       (with-catch
                         (lambda (e) (set! lane0-err e))
                         (lambda ()
                           (let ((hi0 (if (fx< chunk n) chunk n)))
                             (worker-fn 0 (vector-ref p.scratch-bufs 0) 0 hi0))))
                       ;; ALWAYS drain all `dispatched` completion tokens before propagating errors.
                       (let wlp ((rem dispatched))
                         (when (fx> rem 0)
                           (let ((got (msg-channel-get p.done-ch)))
                             (cond
                              ((fixnum? got)
                               (unless (fx= got ep)
                                 (unless worker-err
                                   (set! worker-err
                                     (list 'smp-worker-pool-epoch-mismatch got ep)))))
                              ((pair? got)
                               (unless (and (fixnum? (car got)) (fx= (car got) ep))
                                 (unless worker-err
                                   (set! worker-err
                                     (list 'smp-worker-pool-epoch-mismatch (car got) ep))))
                               (unless worker-err
                                 (set! worker-err (cdr got))))
                              (else
                               (unless worker-err
                                 (set! worker-err
                                   (list 'smp-worker-pool-bad-token got ep))))))
                           (wlp (fx- rem 1))))
                       (when lane0-err (raise lane0-err))
                       (when worker-err
                         (if (pair? worker-err)
                           (error "smp-worker-pool barrier failure" worker-err)
                           (raise worker-err)))
                       (fx+ dispatched 1)))))))
          (mutex-unlock! p.dispatch-mu)
          lanes)))))

;; Zero-thread-creation parallel map into caller-supplied `out` vector.
(def (smp-pool-map-vector! (pool : smp-worker-pool)
                           (fn : :procedure)
                           (items : :vector)
                           (out : :vector))
  => :vector
  (let ((n (vector-length items)))
    (smp-pool-for-each-range!
     pool n
     (lambda (_tid _sbuf lo hi)
       (let lp ((i lo))
         (when (fx< i hi)
           (vector-set! out i (fn i (vector-ref items i)))
           (lp (fx+ i 1))))))
    out))

;; Zero-allocation multi-request speculative draft staging over a persistent
;; Gambit-SMP worker pool. Reuses per-worker pre-allocated `s32vector` scratch
;; buffers (zero `make-s32vector` and zero thread spawn per wave!).
(def (smp-pool-stage-spec-drafts! (pool : smp-worker-pool)
                                  (jobs : :vector)
                                  (out-drafts : :s32vector)
                                  (out-lens : :s32vector)
                                  (stride : :fixnum))
  => :fixnum
  (let* ((n (vector-length jobs))
         (cap (if (fx> stride 0) stride 16)))
    (smp-pool-for-each-range!
     pool n
     (lambda (_tid sbuf lo hi)
       (let ((buf (if (fx>= (s32vector-length sbuf) cap) sbuf (make-s32vector cap 0))))
         (let lp ((idx lo))
           (when (fx< idx hi)
             (let ((job (vector-ref jobs idx)))
               (if (not job)
                 (s32vector-set! out-lens idx 0)
                 (let* ((hist (vector-ref job 0))
                        (hlen (vector-ref job 1))
                        (max-w (vector-ref job 2))
                        (lkey (vector-ref job 3))
                        (lpool (vector-ref job 4))
                        (mw (if (fx< max-w cap) max-w cap)))
                   (if (fx<= mw 0)
                     (s32vector-set! out-lens idx 0)
                     (let* ((nw (if (and lpool (> lkey 0))
                                  (c-kont-lineage-pool-propose-ngram-s32 lpool lkey hist hlen mw 2 buf)
                                  (c-kont-spec-propose-ngram-s32 hist hlen mw 2 buf)))
                            (clamped (cond ((fx< nw 0) 0) ((fx> nw cap) cap) (else nw)))
                            (base (fx* idx cap)))
                       (let cp ((k 0))
                         (when (fx< k clamped)
                           (s32vector-set! out-drafts (fx+ base k) (s32vector-ref buf k))
                           (cp (fx+ k 1))))
                       (s32vector-set! out-lens idx clamped))))))
             (lp (fx+ idx 1)))))))))

;; Zero-allocation multi-request chained FNV-64 prefix-block Merkle hashing
;; over a persistent Gambit-SMP worker pool (ADR-0045).
;; Each entry in `jobs` is `#(tok-s32vec n-toks scope-salt)` or `#f`; hashes
;; are written directly into caller-supplied flat `out-hashes` (`u64vector`,
;; stride `blk-stride`) and per-request block counts into `out-counts`.
(def (smp-pool-hash-prefix-blocks! (pool : smp-worker-pool)
                                   (jobs : :vector)
                                   (tpb : :fixnum)
                                   (out-hashes : :u64vector)
                                   (out-counts : :s32vector)
                                   (blk-stride : :fixnum))
  => :fixnum
  (let ((n (vector-length jobs)))
    (smp-pool-for-each-range!
     pool n
     (lambda (_tid _sbuf lo hi)
       (let lp ((idx lo))
         (when (fx< idx hi)
           (let ((job (vector-ref jobs idx)))
             (if (not job)
               (s32vector-set! out-counts idx 0)
               (let* ((toks (vector-ref job 0))
                      (ntoks (vector-ref job 1))
                      (salt (vector-ref job 2))
                      (max-toks (fx* blk-stride tpb))
                      (eff-toks (if (fx> ntoks max-toks) max-toks ntoks))
                      (nb (c-kont-prefix-block-hashes-s32
                            toks eff-toks tpb salt out-hashes (fx* idx blk-stride))))
                 (s32vector-set! out-counts idx (if (fx< nb 0) 0 nb)))))
           (lp (fx+ idx 1))))))))

;; Process-global lazy default 4-P-core persistent worker pool for live serving.
(def *default-smp-pool-mu* (make-mutex 'kont-default-smp-pool))
(def *default-smp-pool* #f)

(def (ensure-default-smp-pool! (workers : :fixnum := 4)) => smp-worker-pool
  (mutex-lock! *default-smp-pool-mu*)
  (let ((p *default-smp-pool*))
    (if (and (smp-worker-pool? p) (not (smp-worker-pool-closed? p)))
      (begin
        (mutex-unlock! *default-smp-pool-mu*)
        (:- p smp-worker-pool))
      (let ((np (create-smp-worker-pool workers 16)))
        (set! *default-smp-pool* np)
        (mutex-unlock! *default-smp-pool-mu*)
        np))))

(def (shutdown-default-smp-pool!) => :void
  (mutex-lock! *default-smp-pool-mu*)
  (let ((p *default-smp-pool*))
    (set! *default-smp-pool* #f)
    (mutex-unlock! *default-smp-pool-mu*)
    (when p
      (smp-worker-pool-close! p))))
