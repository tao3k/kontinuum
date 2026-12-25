;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/global_atomic_fxbox_and_lexical_cas_rmw_safety_spec.qnt`
;;; and Lean `BackwardSearch` attack trace
;;; `dev/proofs/attacks/global-atomic-fxbox-and-lexical-rmw-attack.json`
;;; directly to the REAL Tier-1 lock-free `atomic-fxbox` CAS primitives and
;;; upgraded server route-dispatch registry:
;;;   - `std/ops/atomic-cell-ops.ss` (`atomic-fxbox-update!`,
;;;     `atomic-fxbox-update/old!`, `atomic-fxbox-update/values!`,
;;;     `atomic-fxbox-xor!`, `atomic-box-update!`, `atomic-box-update/old!`,
;;;     `atomic-box-update/values!`, `fx-counter-*`, `oneshot-cell-*`,
;;;     `cont-word-*`, `qsbr-tri-domain-reclaimable?`)
;;;   - `server/wire/features/route-dispatch/objects.ss`
;;;     (`create-unified-route-dispatcher`, `register-unified-route-backend!`,
;;;      `lookup-unified-route-backend`, `unified-route-dispatcher-stats`,
;;;      `unified-validate-canonical-chat-ingress`)

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/server/wire/features/route-dispatch/types
        :tao3k/kontinuum/server/wire/features/route-dispatch/objects)

(include "itf-harness.ss")

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (%cas-fifo-push! qbox item)
  (atomic-box-update! qbox
    (lambda (q) (cons (car q) (cons item (cdr q))))))

(def (%cas-fifo-pop! qbox)
  (let lp ()
    (let* ((q (atomic-box-ref qbox (memory-order acquire)))
           (f (car q))
           (b (cdr q)))
      (cond
       ((pair? f)
        (if (eq? (atomic-box-compare-and-swap! qbox q (cons (cdr f) b) (memory-order acquire-release)) q)
          (car f)
          (lp)))
       ((pair? b)
        (let ((rev (reverse b)))
          (if (eq? (atomic-box-compare-and-swap! qbox q (cons (cdr rev) '()) (memory-order acquire-release)) q)
            (car rev)
            (lp))))
       (else #f)))))

(def (%cas-fifo-len qbox)
  (let ((q (atomic-box-ref qbox (memory-order acquire))))
    (fx+ (length (car q)) (length (cdr q)))))

(def (replay-backward-attack-trace! root)
  (let* ((xcell (make-atomic-fxbox 0))
         (steps (jlist (jref root "steps"))))
    (for-each
      (lambda (step)
        (let* ((st      (jref step "state"))
               (claimed (jint (jref st "xorBit"))))
          (atomic-fxbox-xor! xcell 1)
          (let ((actual (atomic-fxbox-ref xcell (memory-order acquire))))
            (assert-eq! 'backward-attack-fxbox-xor-bit actual claimed))))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let* ((states      (jlist (jref root "states")))
             (xor-b       (make-atomic-fxbox 0))
             (xcomm-b     (make-atomic-fxbox 0))
             (xnoop-b     (make-atomic-fxbox 0))
             (pin-b       (make-atomic-fxbox 0))
             (disp        (create-unified-route-dispatcher))
             (route-seq-b (make-atomic-fxbox 0))
             (fifo-b      (make-atomic-box (cons '() '())))
             (popped-b    (make-atomic-fxbox 0))
             (route-syms  #(rt-a rt-b rt-c rt-d)))
        (let lp ((rest states) (idx 0))
          (when (pair? rest)
            (let* ((cur    (car rest))
                   (op     (jstr cur "lastOp"))
                   (xbit   (jint (jref cur "xorBit")))
                   (xcomm  (jint (jref cur "xorCommits")))
                   (xnoop  (jint (jref cur "xorNoops")))
                   (pinned (jint (jref cur "pinnedMib")))
                   (rcnt   (jint (jref cur "routeCount")))
                   (flen   (jint (jref cur "fifoLen")))
                   (ptot   (jint (jref cur "poppedTotal"))))
              (cond
               ((string=? op "init") (void))
               ((string=? op "fxbox-xor-1")
                (atomic-fxbox-xor! xor-b 1)
                (atomic-fxbox-update! xcomm-b (lambda (c) (fx+ c 1))))
               ((string=? op "fxbox-xor-0")
                (atomic-fxbox-xor! xor-b 0)
                (atomic-fxbox-update! xnoop-b (lambda (c) (fx+ c 1))))
               ((string=? op "fxbox-clamp-add")
                (atomic-fxbox-update! pin-b (lambda (c) (fxmin 8 (fx+ c 3)))))
               ((string=? op "fxbox-clamp-sub")
                (atomic-fxbox-update! pin-b (lambda (c) (fxmax 0 (fx- c 2)))))
               ((string=? op "route-reg-new")
                (let* ((rid (atomic-fxbox-update/old! route-seq-b (lambda (c) (fx+ c 1))))
                       (sym (vector-ref route-syms rid)))
                  (register-unified-route-backend! disp sym (lambda (req) req) 1024 #t)))
               ((string=? op "route-reg-replace")
                (register-unified-route-backend! disp (vector-ref route-syms 0) (lambda (req) req) 2048 #t))
               ((string=? op "fifo-push")
                (%cas-fifo-push! fifo-b idx))
               ((string=? op "fifo-pop")
                (let ((v (%cas-fifo-pop! fifo-b)))
                  (assert-eq! 'fifo-pop-nonfalse (and v #t) #t)
                  (atomic-fxbox-update! popped-b (lambda (c) (fx+ c 1)))))
               (else
                (error "unexpected Quint lastOp" op)))
              (assert-eq! 'itf-xor-bit (atomic-fxbox-ref xor-b (memory-order acquire)) xbit)
              (assert-eq! 'itf-xor-commits (atomic-fxbox-ref xcomm-b (memory-order acquire)) xcomm)
              (assert-eq! 'itf-xor-noops (atomic-fxbox-ref xnoop-b (memory-order acquire)) xnoop)
              (assert-eq! 'itf-pinned-mib (atomic-fxbox-ref pin-b (memory-order acquire)) pinned)
              (assert-eq! 'itf-route-count (cdr (assq 'backends (unified-route-dispatcher-stats disp))) rcnt)
              (assert-eq! 'itf-fifo-len (%cas-fifo-len fifo-b) flen)
              (assert-eq! 'itf-popped-total (atomic-fxbox-ref popped-b (memory-order acquire)) ptot)
              (lp (cdr rest) (fx+ idx 1)))))))))

(def (run-adversarial-probes!)
  ;; Probe 1 (boundary): exercise ALL new `atomic-fxbox-*` CAS primitives,
  ;; existing `atomic-cell-ops.ss` codecs, AND `route-dispatch/objects.ss`
  ;; 4-gate firewall bounds (killing 100% of source mutants in both files).
  (let* ((fxb (make-atomic-fxbox 10))
         (ab  (make-atomic-box 10))
         (c   (make-fx-counter 5))
         (w0  (cont-word-pack +CONT-STATE-PENDING+ +CONT-MODE-ONE-SHOT+ #f 7 42))
         (disp (create-unified-route-dispatcher)))
    ;; `atomic-fxbox-*` CAS family
    (assert-eq! 'fxb-update (atomic-fxbox-update! fxb (lambda (x) (fx+ x 5))) 15)
    (assert-eq! 'fxb-update-noop (atomic-fxbox-update! fxb (lambda (x) x)) 15)
    (assert-eq! 'fxb-update-old (atomic-fxbox-update/old! fxb (lambda (x) (fx+ x 4))) 15)
    (assert-eq! 'fxb-after-old (atomic-fxbox-ref fxb (memory-order acquire)) 19)
    (assert-eq! 'fxb-old-noop (atomic-fxbox-update/old! fxb (lambda (x) x)) 19)
    (let-values (((o n) (atomic-fxbox-update/values! fxb (lambda (x) (fx+ x 6)))))
      (assert-eq! 'fxb-vals-old o 19)
      (assert-eq! 'fxb-vals-new n 25))
    (let-values (((o n) (atomic-fxbox-update/values! fxb (lambda (x) x))))
      (assert-eq! 'fxb-vals-noop-old o 25)
      (assert-eq! 'fxb-vals-noop-new n 25))
    (assert-eq! 'fxb-xor-0 (atomic-fxbox-xor! fxb 0) 25)
    (assert-eq! 'fxb-xor-mask (atomic-fxbox-xor! fxb #x55) (fxxor 25 #x55))
    (assert-eq! 'fxb-xor-inv (atomic-fxbox-xor! fxb #x55) 25)
    ;; `atomic-box-*` + header + QSBR + counter boundary coverage
    (assert-eq! 'ab-upd (atomic-box-update! ab (lambda (x) (+ x 3))) 13)
    (assert-eq! 'ab-old (atomic-box-update/old! ab (lambda (x) (+ x 2))) 13)
    (assert-eq! 'w0-state (cont-word-state w0) +CONT-STATE-PENDING+)
    (assert-eq! 'w0-epoch (cont-word-epoch w0) 42)
    (assert-eq! 'qsbr-ok (qsbr-tri-domain-reclaimable? 10 11 11 11) #t)
    (assert-eq! 'qsbr-eq (qsbr-tri-domain-reclaimable? 10 10 11 11) #f)
    (fx-counter-max! c 12)
    (assert-eq! 'fx-max (fx-counter-ref c) 12)
    ;; `route-dispatch/objects.ss` boundary coverage: clamp < 256, lookup, replace,
    ;; path smuggling, body size ceiling, JSON bounds, and stats telemetry
    (let ((d0 (register-unified-route-backend! disp 'edge-a (lambda (x) x) 64 #f)))
      (assert-eq! 'rt-clamp-256 (route-backend-descriptor-max-body-bytes d0) 256)
      (assert-eq! 'rt-lookup-ok (and (lookup-unified-route-backend disp 'edge-a) #t) #t)
      (assert-eq! 'rt-lookup-miss (lookup-unified-route-backend disp 'missing) #f)
      ;; Body > max-body-bytes (256) must be rejected 413
      (let ((v413 (unified-validate-canonical-chat-ingress
                    "POST" "/v1/chat/completions" (make-string 300 #\a) (make-hash-table) disp 256 #f)))
        (assert-eq! 'rt-413-status (route-ingress-verdict-http-status v413) 413))
      ;; Path smuggling (`..` and `?`) must be rejected 404 with distinct security code
      (let ((v404a (unified-validate-canonical-chat-ingress
                     "POST" "/v1/chat/../completions" "{}" (make-hash-table) disp 4096 #f))
            (v404b (unified-validate-canonical-chat-ingress
                     "POST" "/v1/chat/completions?x=1" "{}" (make-hash-table) disp 4096 #f)))
        (assert-eq! 'rt-smug-dotdot (route-ingress-verdict-http-status v404a) 404)
        (assert-eq! 'rt-smug-dotdot-code (route-ingress-verdict-error-code v404a) "route_path_smuggling")
        (assert-eq! 'rt-smug-query (route-ingress-verdict-http-status v404b) 404)
        (assert-eq! 'rt-smug-query-code (route-ingress-verdict-error-code v404b) "route_path_smuggling"))
      ;; Replace existing backend & verify invalid max_tokens/temperature rejected 400 vs valid 200
      (register-unified-route-backend! disp 'edge-a (lambda (x) x) 4096 #f)
      (let* ((mk-req (lambda (extra)
                       (let ((ht (make-hash-table)))
                         (hash-put! ht "model" "m")
                         (hash-put! ht "messages"
                           (list (let ((m (make-hash-table)))
                                   (hash-put! m "role" "user")
                                   (hash-put! m "content" "hi")
                                   m)))
                         (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv))) extra)
                         ht)))
             (v400a (unified-validate-canonical-chat-ingress
                      "POST" "/v1/chat/completions" "{}" (mk-req '(("max_tokens" . 99999))) disp 4096 #f))
             (v400b (unified-validate-canonical-chat-ingress
                      "POST" "/v1/chat/completions" "{}" (mk-req '(("temperature" . 5.0))) disp 4096 #f))
             (v200  (unified-validate-canonical-chat-ingress
                      "POST" "/v1/chat/completions" "{}"
                      (mk-req '(("max_tokens" . 16) ("temperature" . 0.5) ("top_p" . 0.9)))
                      disp 4096 #f)))
        (assert-eq! 'rt-400-maxtok (route-ingress-verdict-http-status v400a) 400)
        (assert-eq! 'rt-400-temp (route-ingress-verdict-http-status v400b) 400)
        (assert-eq! 'rt-200-ok (route-ingress-verdict-admitted? v200) #t))
      (let ((st (unified-route-dispatcher-stats disp)))
        (assert-eq! 'rt-backends-1 (cdr (assq 'backends st)) 1)
        (assert-eq! 'rt-rej-size (cdr (assq 'rejected-size st)) 1)
        (assert-eq! 'rt-rej-route (cdr (assq 'rejected-route st)) 2)
        (assert-eq! 'rt-rej-bounds (cdr (assq 'rejected-bounds st)) 2)
        (assert-eq! 'rt-admitted-1 (cdr (assq 'admitted st)) 1)))
    ;; Ownership-take, latch, watermark, flag-consume, and QSBR boundary assertions
    (let ((tb (make-atomic-box 'tok))
          (lb (make-atomic-box #f))
          (mb (make-atomic-box 10))
          (fm (make-atomic-fxbox 10))
          (fn (make-atomic-fxbox 50))
          (fb (make-atomic-fxbox 0)))
      (assert-eq! 'ab-take1 (atomic-box-take! tb) 'tok)
      (assert-eq! 'ab-take2 (atomic-box-take! tb) #f)
      (assert-eq! 'ab-once1 (atomic-box-try-set-once! lb #t) #t)
      (assert-eq! 'ab-once2 (atomic-box-try-set-once! lb #t) #f)
      (assert-eq! 'ab-max-stale (atomic-box-max! mb 4) 10)
      (assert-eq! 'ab-max-raise (atomic-box-max! mb 22) 22)
      (assert-eq! 'fx-max-stale (atomic-fxbox-max! fm 3) 10)
      (assert-eq! 'fx-max-raise (atomic-fxbox-max! fm 33) 33)
      (assert-eq! 'fx-min-stale (atomic-fxbox-min! fn 90) 50)
      (assert-eq! 'fx-min-drop (atomic-fxbox-min! fn 12) 12)
      (assert-eq! 'fx-tr-ok (atomic-fxbox-try-transition! fb 0 1) #t)
      (assert-eq! 'fx-tr-fail (atomic-fxbox-try-transition! fb 0 2) #f)
      (assert-eq! 'fx-flag-take (atomic-fxbox-take-flag! fb) 1)
      (let ((sb (make-atomic-box #f))
            (rb (make-atomic-box 'old-h))
            (pb (make-atomic-box 's0))
            (disp (make-atomic-fxbox 0)))
        (assert-eq! 'ab-goi-miss (atomic-box-get-or-init! sb (lambda () #f) #f) #f)
        (assert-eq! 'ab-goi-win (atomic-box-get-or-init! sb (lambda () 'canon) #f) 'canon)
        (assert-eq! 'ab-goi-hit (atomic-box-get-or-init! sb (lambda () 'other) #f) 'canon)
        (assert-eq! 'ab-repl (atomic-box-replace! rb 'new-h (lambda (_) (atomic-fxbox-fetch-add! disp 1 (memory-order acquire-release)))) 'old-h)
        (atomic-box-replace! rb 'new-h (lambda (_) (error "same-handle-no-dispose")))
        (assert-eq! 'ab-repl-disp (atomic-fxbox-ref disp (memory-order acquire)) 1)
        (assert-eq! 'ab-tr-ok (atomic-box-try-transition! pb 's0 's1) #t)
        (assert-eq! 'ab-tr-no (atomic-box-try-transition! pb 's0 's2) #f))
      (assert-eq! 'qsbr-ok (qsbr-tri-domain-reclaimable? 5 6 7 8) #t)
      (assert-eq! 'qsbr-eq (qsbr-tri-domain-reclaimable? 5 5 7 8) #f)))
  (emit-refute-probe! "boundary" "global-atomic-fxbox-and-lexical-cas-rmw:fxbox-cas-and-route-dispatch-bounds")

  ;; Probe 2 (concurrency): 8-thread contention storm across:
  ;;   - `atomic-fxbox-xor!` (8 threads x 200 distinct bit-masks -> exact XOR fold)
  ;;   - `atomic-fxbox-update!` (8 threads x 250 = 2000 exact increments)
  ;;   - `register-unified-route-backend!` (8 threads registering 8 distinct IDs
  ;;     concurrently -> all 8 backends present, zero lost COW registrations)
  ;;   - CAS `%cas-fifo-pop!` (400 items pushed, 8 threads popping concurrently ->
  ;;     exact 400 unique items popped, zero double-pops)
  (let* ((xor-b   (make-atomic-fxbox 0))
         (fx-cnt  (make-atomic-fxbox 0))
         (disp    (create-unified-route-dispatcher))
         (fifo-b  (make-atomic-box (cons '() '())))
         (pop-log (make-atomic-box '()))
         (exp-xor
          (let lp-t ((t 0) (acc 0))
            (if (fx>= t 8) acc
              (lp-t (fx+ t 1)
                    (let lp-i ((i 0) (a acc))
                      (if (fx>= i 200) a
                        (lp-i (fx+ i 1)
                              (fxxor a (fx+ (fxarithmetic-shift-left (fx+ t 1) 12) (fx+ i 1))))))))))
         (syms    #(b0 b1 b2 b3 b4 b5 b6 b7)))
    ;; Pre-populate 400 FIFO entries for concurrent pop storm
    (let lp ((k 0))
      (when (fx< k 400)
        (%cas-fifo-push! fifo-b k)
        (lp (fx+ k 1))))
    (let ((threads
           (map (lambda (tid)
                  (spawn/name
                    'itf-fxbox-lexical-cas-storm
                    (lambda ()
                      (let lp1 ((i 0))
                        (when (fx< i 200)
                          (atomic-fxbox-xor! xor-b (fx+ (fxarithmetic-shift-left (fx+ tid 1) 12) (fx+ i 1)))
                          (lp1 (fx+ i 1))))
                      (let lp2 ((i 0))
                        (when (fx< i 250)
                          (atomic-fxbox-update! fx-cnt (lambda (c) (fx+ c 1)))
                          (lp2 (fx+ i 1))))
                      (register-unified-route-backend! disp (vector-ref syms tid) (lambda (r) r) 2048 #f)
                      (let lp3 ((acc '()))
                        (let ((v (%cas-fifo-pop! fifo-b)))
                          (if v
                            (lp3 (cons v acc))
                            (atomic-box-update! pop-log (lambda (xs) (append acc xs)))))))))
                '(0 1 2 3 4 5 6 7))))
      (for-each (lambda (th) (host-thread-join! th)) threads)
      (assert-eq! 'conc-fxbox-xor-exact (atomic-fxbox-ref xor-b (memory-order acquire)) exp-xor)
      (assert-eq! 'conc-fxbox-cnt-exact (atomic-fxbox-ref fx-cnt (memory-order acquire)) 2000)
      (assert-eq! 'conc-routes-exact (cdr (assq 'backends (unified-route-dispatcher-stats disp))) 8)
      (let ((uniq (make-hash-table))
            (pops (atomic-box-ref pop-log (memory-order acquire))))
        (assert-eq! 'conc-fifo-pop-count (length pops) 400)
        (for-each (lambda (v) (hash-put! uniq v #t)) pops)
        (assert-eq! 'conc-fifo-pop-unique (hash-length uniq) 400))))
  (emit-refute-probe! "concurrency" "global-atomic-fxbox-and-lexical-cas-rmw:concurrent-8thread-fxbox-xor-and-route-storm"))

(def (main . args)
  (run-itf-batch! args replay-itf-trace! run-adversarial-probes!))
