;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kontinuum.Server.SpeculativePlane.EgressBroker
;;; Feature: speculative-pipeline-vsync-lifecycle-closure
;;;
;;; Post-step SSE egress worker built directly on Gerbil Scheme's native
;;; Actor-Fanout `:std/sync/channel` (128B-padded lock-free Vyukov MPMC with
;;; built-in EOF drain) and `:std/sync/completion` (zero custom mutexes,
;;; zero custom condvars, zero custom fan-out broker abstraction).
;;; Strictly ZERO `Any` / `:t`, ZERO FFI.

(import :gerbil/runtime/thread
        :std/actor/state
        :std/sync/atomic
        :std/sync/channel
        :std/sync/completion
        :std/sync/concurrent
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines)

(export start-fanout-post-worker!
        stop-fanout-post-worker!
        fanout-post-worker-active?
        fanout-post-emit-token!
        fanout-post-emit-token-nosig!
        fanout-post-egress-flush-signal!
        fanout-post-emit-done!
        fanout-post-discard-stream-tail!
        fanout-post-clear-stream-tails!
        fanout-post-stream-tail-count
        fanout-post-egress-metrics)

;; Minimal lifecycle handle pairing Gerbil's native closeable Channel and Completion.
(defstruct %post-egress-handle
  ((ch        : Channel)
   (done-comp : Completion))
  final: #t)

(def *post-enq* (make-atomic-fxbox 0))
(def *post-batches* (make-atomic-fxbox 0))
(def *post-coalesced* (make-atomic-fxbox 0))
(def *post-ascii-fast* (make-atomic-fxbox 0))
(def *post-batch-flushes* (make-atomic-fxbox 0))
(def *post-inline-fallbacks* (make-atomic-fxbox 0))
(def *post-worker-restarts* (make-atomic-fxbox 0))
(def *post-worker-stops* (make-atomic-fxbox 0))
(def *stream-tail-discards* (make-atomic-fxbox 0))
(defstruct %stream-tail-state
  (table
   live-box)
  final: #t)
(def *stream-utf8-tail-box*
  (make-atomic-box
    (%stream-tail-state (make-concurrent-table 256 equal? equal?-hash)
                        (make-atomic-fxbox 0))))

(def (fanout-post-stream-tail-count) => :fixnum
  (let ((st (:- (atomic-box-ref *stream-utf8-tail-box* (memory-order acquire))
                %stream-tail-state)))
    (fxmax 0 (:- (atomic-fxbox-ref (%stream-tail-state-live-box st) (memory-order acquire))
                 :fixnum))))

(def (fanout-post-worker-active? (st : server-state)) => :boolean
  (using (s st :- server-state)
    (and (%post-egress-handle? s.post-chan)
         (using (h (:- s.post-chan %post-egress-handle) :- %post-egress-handle)
           (not (channel-closed? h.ch))))))

(def (fanout-post-egress-metrics)
  (let ((rs (req-egress-stats)))
    (hash ("batches" (atomic-fxbox-ref *post-batches* (memory-order acquire)))
          ("coalesced_items" (atomic-fxbox-ref *post-coalesced* (memory-order acquire)))
          ("wake_signals" 0)
          ("wake_skipped_active" 0)
          ("batched_flushes" (atomic-fxbox-ref *post-batch-flushes* (memory-order acquire)))
          ("ascii_fastpath_hits" (atomic-fxbox-ref *post-ascii-fast* (memory-order acquire)))
          ("inline_fallbacks" (atomic-fxbox-ref *post-inline-fallbacks* (memory-order acquire)))
          ("worker_restarts" (atomic-fxbox-ref *post-worker-restarts* (memory-order acquire)))
          ("worker_stops" (atomic-fxbox-ref *post-worker-stops* (memory-order acquire)))
          ("stream_tail_live" (fanout-post-stream-tail-count))
          ("stream_tail_discards" (atomic-fxbox-ref *stream-tail-discards* (memory-order acquire)))
          ("req_events_enqueued" (cdr (assq 'events_enqueued rs)))
          ("req_wake_signals" (cdr (assq 'wake_signals rs)))
          ("req_wake_skipped_active" (cdr (assq 'wake_skipped_active rs))))))

(def (%u8-all-ascii? (bv : :u8vector) (n : :fixnum)) => :boolean
  (let lp ((i 0)) => :boolean
    (or (fx>= i n)
        (and (fx< (u8vector-ref bv i) #x80)
             (lp (fx+ i 1))))))

(def (%stream-tail-put! (rid : :string) (rem : :u8vector)) => :void
  (let* ((st   (:- (atomic-box-ref *stream-utf8-tail-box* (memory-order acquire))
                   %stream-tail-state))
         (tbl  (%stream-tail-state-table st))
         (had? (u8vector? (concurrent-table-ref tbl rid #f))))
    (concurrent-table-set! tbl rid rem)
    (unless had?
      (atomic-fxbox-fetch-add! (%stream-tail-state-live-box st) 1 (memory-order release))))
  (void))

(def (%stream-tail-delete! (rid : :string)) => :boolean
  (let* ((st   (:- (atomic-box-ref *stream-utf8-tail-box* (memory-order acquire))
                   %stream-tail-state))
         (tbl  (%stream-tail-state-table st))
         (prev (concurrent-table-ref tbl rid #f)))
    (if prev
      (begin
        (concurrent-table-delete! tbl rid)
        (atomic-fxbox-fetch-add! (%stream-tail-state-live-box st) -1 (memory-order release))
        #t)
      #f)))

(def (fanout-post-discard-stream-tail! (rid : :string)) => :boolean
  (if (%stream-tail-delete! rid)
    (begin
      (atomic-fxbox-fetch-add! *stream-tail-discards* 1 (memory-order relaxed))
      #t)
    #f))

(def (fanout-post-clear-stream-tails!) => :void
  (atomic-box-set!
    *stream-utf8-tail-box*
    (%stream-tail-state (make-concurrent-table 256 equal? equal?-hash)
                        (make-atomic-fxbox 0))
    (memory-order release))
  (void))

(def (%emit-stream-utf8-token! tok (req : gen-req) (tok-id : :fixnum) (scratch #f)) => :void
  (using (r req :- gen-req)
    (let-values (((raw rlen)
                  (if (u8vector? scratch)
                    (let* ((sb (:- scratch :u8vector))
                           (n (:- (c-kont-tok-decode-piece-into-u8 tok tok-id sb) :fixnum)))
                      (cond ((fx<= n 0) (values sb 0))
                            ((fx<= n (u8vector-length sb)) (values sb n))
                            (else (let ((big (:- (c-kont-tok-decode-piece-u8 tok tok-id) :u8vector)))
                                    (values big (u8vector-length big))))))
                    (let ((v (:- (c-kont-tok-decode-piece-u8 tok tok-id) :u8vector)))
                      (values v (u8vector-length v))))))
      (when (fx> rlen 0)
        (let* ((st   (:- (atomic-box-ref *stream-utf8-tail-box* (memory-order acquire))
                         %stream-tail-state))
               (prev (concurrent-table-ref (%stream-tail-state-table st) r.id #f)))
          (if (and (not prev) (%u8-all-ascii? raw rlen))
            (begin
              (atomic-fxbox-fetch-add! *post-ascii-fast* 1 (memory-order relaxed))
              (req-push-event! req (cons 'token (:- (c-kont-utf8-decode-slice raw 0 rlen) :string))))
            (let* ((plen (if (u8vector? prev) (u8vector-length (:- prev :u8vector)) 0))
                   (comb (if (fx= plen 0)
                           raw
                           (let ((b (make-u8vector (fx+ plen rlen) 0)))
                             (subu8vector-move! (:- prev :u8vector) 0 plen b 0)
                             (subu8vector-move! raw 0 rlen b plen)
                             b)))
                   (clen (fx+ plen rlen))
                   (cut (:- (c-kont-utf8-complete-prefix-len comb clen) :fixnum)))
              (if (fx< cut clen)
                (let ((rem (make-u8vector (fx- clen cut) 0)))
                  (subu8vector-move! comb cut clen rem 0)
                  (%stream-tail-put! r.id rem))
                (when (fx> plen 0)
                  (%stream-tail-delete! r.id)))
              (when (fx> cut 0)
                (req-push-event! req (cons 'token (:- (c-kont-utf8-decode-slice comb 0 cut) :string))))))))))
  (void))

(def (%flush-stream-utf8-tail! (req : gen-req)) => :void
  (using (r req :- gen-req)
    (let* ((st   (:- (atomic-box-ref *stream-utf8-tail-box* (memory-order acquire))
                     %stream-tail-state))
           (prev (concurrent-table-ref (%stream-tail-state-table st) r.id #f)))
      (when prev
        (%stream-tail-delete! r.id))
      (when (and (u8vector? prev) (fx> (u8vector-length (:- prev :u8vector)) 0))
        (let ((pv (:- prev :u8vector)))
          (req-push-event! req (cons 'token (:- (c-kont-utf8-decode-slice pv 0 (u8vector-length pv)) :string)))))))
  (void))

(def (%dispatch-post-msg! tok msg scratch) => :void
  (when (vector? msg)
    (let ((tag (vector-ref msg 0))
          (req (vector-ref msg 1))
          (arg (vector-ref msg 2)))
      (cond
       ((eq? tag 'token) (%emit-stream-utf8-token! tok req arg scratch))
       ((eq? tag 'done)
        (%flush-stream-utf8-tail! req)
        (req-push-event! req (cons 'done arg)))))))

(def (stop-fanout-post-worker! (st : server-state)) => :void
  (using (s st :- server-state)
    (let ((cur s.post-chan))
      (when (%post-egress-handle? cur)
        (set! s.post-chan #f)
        (using (h (:- cur %post-egress-handle) :- %post-egress-handle)
          (unless (channel-closed? h.ch)
            (atomic-fxbox-fetch-add! *post-worker-stops* 1 (memory-order relaxed))
            (channel-close h.ch))
          (completion-wait! h.done-comp)))))
  (void))

(def (start-fanout-post-worker! (st : server-state)) => :void
  (using (s st :- server-state)
    (when (%post-egress-handle? s.post-chan)
      (atomic-fxbox-fetch-add! *post-worker-restarts* 1 (memory-order relaxed))
      (stop-fanout-post-worker! st))
    (let* ((ch (make-channel))
           (done-comp (make-completion 'kont-post-egress-done))
           (handle (make-%post-egress-handle ch done-comp)))
      (set! s.post-chan handle)
      (spawn-actor
        (lambda ()
          (actor-local-state)
          (unwind-protect
            (let ((scratch (make-u8vector 256 0)))
              (let loop ()
                (let ((m0 (channel-get ch #f #!eof)))
                  (unless (eof-object? m0)
                    (%dispatch-post-msg! s.tok m0 scratch)
                    (let drain ((cnt 1 :- :fixnum))
                      (let ((mn (if (fx< cnt 64)
                                  (channel-try-get ch #f)
                                  #f)))
                        (cond
                         ((and mn (not (eof-object? mn)))
                          (%dispatch-post-msg! s.tok mn scratch)
                          (drain (fx+ cnt 1)))
                         (else
                          (atomic-fxbox-fetch-add! *post-batches* 1 (memory-order relaxed))
                          (when (fx> cnt 1)
                            (atomic-fxbox-fetch-add! *post-coalesced* cnt (memory-order relaxed)))
                          (unless (eof-object? mn)
                            (loop))))))))))
            (completion-post! done-comp #t)))
        '()
        'kont-post-egress
        #f)))
  (void))

;; Non-blocking enqueue into Gerbil's native `:std/sync/channel`; returns `#f`
;; if the channel has been closed so the caller fails closed to inline emit.
(def (%post-egress-try-put! (h : %post-egress-handle) msg) => :boolean
  (using (hh h :- %post-egress-handle)
    (if (channel-closed? hh.ch)
      (begin
        (atomic-fxbox-fetch-add! *post-inline-fallbacks* 1 (memory-order relaxed))
        #f)
      (with-catch
        (lambda (_ex)
          (atomic-fxbox-fetch-add! *post-inline-fallbacks* 1 (memory-order relaxed))
          #f)
        (lambda ()
          (channel-put hh.ch msg)
          (atomic-fxbox-fetch-add! *post-enq* 1 (memory-order relaxed))
          #t)))))

(def (fanout-post-emit-token! (st : server-state) (req : gen-req) (tok-id : :fixnum)) => :void
  (using (s st :- server-state)
    (let ((chan s.post-chan))
      (unless (and (%post-egress-handle? chan)
                   (%post-egress-try-put! (:- chan %post-egress-handle) (vector 'token req tok-id)))
        (%emit-stream-utf8-token! s.tok req tok-id))))
  (void))

(def (fanout-post-emit-token-nosig! (st : server-state) (req : gen-req) (tok-id : :fixnum)) => :void
  (using (s st :- server-state)
    (let ((chan s.post-chan))
      (unless (and (%post-egress-handle? chan)
                   (%post-egress-try-put! (:- chan %post-egress-handle) (vector 'token req tok-id)))
        (%emit-stream-utf8-token! s.tok req tok-id))))
  (void))

(def (fanout-post-egress-flush-signal! (st : server-state)) => :void
  (using (s st :- server-state)
    (when (%post-egress-handle? s.post-chan)
      (atomic-fxbox-fetch-add! *post-batch-flushes* 1 (memory-order relaxed))))
  (void))

(def (fanout-post-emit-done! (st : server-state) (req : gen-req) (payload : :list)) => :void
  (using (s st :- server-state)
    (let ((chan s.post-chan))
      (unless (and (%post-egress-handle? chan)
                   (%post-egress-try-put! (:- chan %post-egress-handle) (vector 'done req payload)))
        (%flush-stream-utf8-tail! req)
        (req-push-event! req (cons 'done payload)))))
  (void))
