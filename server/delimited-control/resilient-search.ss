;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Delimited-Continuation Amplification — Live SIGKILL Worker Crash
;;; Self-Healing & Entropy-Gated Epistemic Tree Pruning (`REQ-IDWR-31`).
;;;   First explicit feature module under `Server.delimited-control` (`init.ss`):
;;;     1. `with-resilient-continuation-supervisor` / `idwr-eff-resilient-decode!`:
;;;        When the Worker OS process dies unexpectedly (real `SIGKILL`), captures
;;;        the exact suspended Scheme stack via native `:std/control` atomic one-shot
;;;        delimited continuation, respawns a fresh Worker OS process from `KIDX0002`,
;;;        retries the interrupted decode cleanly, and resumes `(k recovered-result)`!
;;;     2. `with-pruned-epistemic-tree` / `idwr-eff-branch-choice!` / `idwr-eff-prune-branch!`:
;;;        Promotes ONE captured continuation to COW multi-shot (`promote-one-shot-continuation!`)
;;;        across N >= 3 branches while wrapping each branch in a per-branch abort prompt
;;;        (`prune-tag`), allowing low-confidence branches to short-circuit via
;;;        `abort-current-continuation` and save full-depth 30L/40L Metal AMX compute!

(import :std/sync/atomic :std/control
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-command-line
                 host-process-handle-pid
                 host-process-handle-status)
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker
        :tao3k/kontinuum/server/idwr-mesh/worker-session
        :tao3k/kontinuum/server/delimited-control/control-plane
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close!))

(export
  idwr-resilient-pruned-admitted?
  ResilientSearchEngine.
  make-resilient-search-engine
  session-worker-pid
  with-resilient-continuation-supervisor
  idwr-eff-resilient-decode!
  with-pruned-epistemic-tree
  idwr-eff-branch-choice!
  idwr-eff-prune-branch!
  resilient-search-telemetry resilient-search-fault-count reset-resilient-search-fault-count!)

(def *resilient-search-fault-count* (make-atomic-fxbox 0))
(def (resilient-search-fault-count) => :fixnum (atomic-fxbox-ref *resilient-search-fault-count* (memory-order acquire)))
(def (reset-resilient-search-fault-count!) => :void (atomic-fxbox-set! *resilient-search-fault-count* 0 (memory-order release)) (void))
(def (%resilient-search-record-fault! _e) (atomic-fxbox-fetch-add! *resilient-search-fault-count* 1 (memory-order relaxed)) (void))

(def (idwr-resilient-pruned-admitted? crashes-injected crashes-recovered resumed-ok
                                      branches-explored branches-pruned tokens-saved
                                      max-active-big coord-gpu total-nan)
  (= 1 (c-kont-idwr-resilient-pruned-admitted
         crashes-injected crashes-recovered resumed-ok
         branches-explored branches-pruned tokens-saved
         max-active-big coord-gpu total-nan)))

(def (%now-ms)
  (* 1000.0 (host-clock-now-s)))

(def (session-worker-pid sess)
  (let ((p (atomic-box-ref (.@ sess proc-box))))
    (if p (host-process-handle-pid p) 0)))

(.def (ResilientSearchEngine. self [EpistemicEngine.])
  engine-id:             'resilient-delimited-search-engine
  role:                  'crash-resilient-pruned-search
  plane:                 #f
  recovery-tag:          #f
  tree-tag:              #f
  prune-tag:             #f
  next-port-box:         #f
  crashes-recovered-box: #f
  recovery-ms-box:       #f
  resumed-ok-box:        #f
  branches-explored-box: #f
  branches-pruned-box:   #f
  tokens-saved-box:      #f)

(def (make-resilient-search-engine p-plane (p-recovery-port-base 19450))
  (.o (:: @ ResilientSearchEngine.)
    plane:                 p-plane
    recovery-tag:          (make-continuation-prompt-tag 'idwr-crash-recover)
    tree-tag:              (make-continuation-prompt-tag 'idwr-pruned-tree)
    prune-tag:             (make-continuation-prompt-tag 'idwr-branch-prune)
    next-port-box:         (make-atomic-box p-recovery-port-base)
    crashes-recovered-box: (make-atomic-box 0)
    recovery-ms-box:       (make-atomic-box 0.0)
    resumed-ok-box:        (make-atomic-box 0)
    branches-explored-box: (make-atomic-box 0)
    branches-pruned-box:   (make-atomic-box 0)
    tokens-saved-box:      (make-atomic-box 0)))

(def (%respawn-worker! engine)
  (let* ((t0 (%now-ms))
         (sess (.@ (.@ engine plane) session))
         (old-proc (atomic-box-ref (.@ sess proc-box)))
         (new-port (atomic-box-ref (.@ engine next-port-box))))
    (atomic-box-set! (.@ engine next-port-box) (+ new-port 1))
    ;; Reap dead OS worker cleanly without blocking
    (when old-proc
      (with-catch %resilient-search-record-fault! (lambda () (host-process-handle-status old-proc)))
      (with-catch %resilient-search-record-fault! (lambda () (host-port-close! old-proc))))
    (atomic-box-set! (.@ sess proc-box) #f)
    (atomic-box-set! (.@ sess client-box) #f)
    (session-open-worker! sess (car (host-process-command-line)) new-port)
    (let ((dt (- (%now-ms) t0)))
      (atomic-box-set! (.@ engine crashes-recovered-box)
                (+ (atomic-box-ref (.@ engine crashes-recovered-box)) 1))
      (atomic-box-set! (.@ engine recovery-ms-box) dt)
      dt)))

(def (with-resilient-continuation-supervisor engine thunk)
  (let ((rtag (.@ engine recovery-tag))
        (plane (.@ engine plane)))
    (letrec ((run-supervised
               (lambda (th)
                 (call-with-continuation-prompt
                   (lambda () (with-idwr-control-plane plane th))
                   rtag
                   (lambda (eff)
                     (let ((raw-k (car eff))
                           (retry-fn (cadr eff)))
                       (%respawn-worker! engine)
                       (let ((recovered-val (with-idwr-control-plane plane retry-fn)))
                         (atomic-box-set! (.@ engine resumed-ok-box) 1)
                         (run-supervised (lambda () (raw-k recovered-val))))))))))
      (run-supervised thunk))))

(def (idwr-eff-resilient-decode! engine prompt-str task-kind target-tokens
                                 (headroom-mb 6144) (mid-headroom-mb 0))
  (let* ((plane (.@ engine plane))
         (do-decode (lambda ()
                      (idwr-eff-decode! plane prompt-str task-kind target-tokens
                                        headroom-mb mid-headroom-mb))))
    (let ((res (with-catch (lambda (_e) (%resilient-search-record-fault! _e) 'worker-dead) do-decode)))
      (if (eq? res 'worker-dead)
        ;; Shift via native atomic one-shot continuation to Crash-Recovery Handler!
        (call-with-one-shot-composable-continuation
          (lambda (raw-k)
            (abort-current-continuation (.@ engine recovery-tag)
                                        (list raw-k do-decode)))
          (.@ engine recovery-tag))
        res))))

(def (with-pruned-epistemic-tree engine thunk)
  ;; Multi-shot promoted delimited continuation tree search with per-branch abort pruning!
  (let ((ttag (.@ engine tree-tag))
        (ptag (.@ engine prune-tag))
        (plane (.@ engine plane)))
    (call-with-continuation-prompt
      thunk
      ttag
      (lambda (eff)
        (let ((raw-k (car eff))
              (candidates (cadr eff)))
          (promote-one-shot-continuation! raw-k)
          (atomic-box-set! (.@ plane multishot-promoted-box) 1)
          (map (lambda (cand)
                 (atomic-box-set! (.@ engine branches-explored-box)
                           (+ (atomic-box-ref (.@ engine branches-explored-box)) 1))
                 (let ((branch-res
                         (call-with-continuation-prompt
                           (lambda () (raw-k cand))
                           ptag
                           (lambda (prune-info)
                             ;; Early-aborted branch: record saved compute, never run remaining layers!
                             (let ((saved (car prune-info))
                                   (reason (cadr prune-info)))
                               (atomic-box-set! (.@ engine branches-pruned-box)
                                         (+ (atomic-box-ref (.@ engine branches-pruned-box)) 1))
                               (atomic-box-set! (.@ engine tokens-saved-box)
                                         (+ (atomic-box-ref (.@ engine tokens-saved-box)) saved))
                               `((pruned . #t)
                                 (reason . ,reason)
                                 (tokens-saved . ,saved)))))))
                   (cons (car cand) branch-res)))
               candidates))))))

(def (idwr-eff-branch-choice! engine candidate-specs)
  (call-with-one-shot-composable-continuation
    (lambda (raw-k)
      (abort-current-continuation (.@ engine tree-tag)
                                  (list raw-k candidate-specs)))
    (.@ engine tree-tag)))

(def (idwr-eff-prune-branch! engine saved-tokens reason)
  (abort-current-continuation (.@ engine prune-tag)
                              (list saved-tokens reason)))

(def (resilient-search-telemetry engine crashes-injected)
  (let* ((plane (.@ engine plane))
         (cr (atomic-box-ref (.@ engine crashes-recovered-box)))
         (rm (atomic-box-ref (.@ engine recovery-ms-box)))
         (ok (atomic-box-ref (.@ engine resumed-ok-box)))
         (be (atomic-box-ref (.@ engine branches-explored-box)))
         (bp (atomic-box-ref (.@ engine branches-pruned-box)))
         (ts (atomic-box-ref (.@ engine tokens-saved-box)))
         (ab (atomic-box-ref (.@ plane max-active-big-box)))
         (nan (atomic-box-ref (.@ plane total-nan-box))))
    `((crashes-injected  . ,crashes-injected)
      (crashes-recovered . ,cr)
      (recovery-ms       . ,rm)
      (resumed-ok        . ,ok)
      (branches-explored . ,be)
      (branches-pruned   . ,bp)
      (tokens-saved      . ,ts)
      (max-active-big    . ,ab)
      (total-nan-inf     . ,nan)
      (req31-ok          . ,(idwr-resilient-pruned-admitted?
                              crashes-injected cr ok be bp ts ab 0 nan)))))
