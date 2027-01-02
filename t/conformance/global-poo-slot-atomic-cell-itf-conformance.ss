;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/global_poo_slot_atomic_cell_safety_spec.qnt` and Lean
;;; `BackwardSearch` attack trace `dev/proofs/attacks/global-poo-slot-double-release-attack.json`
;;; directly to the REAL production Gerbil modules:
;;;   - `runtime/emmu-kv/mesh-serving-sync-governor.ss`
;;;   - `server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle.ss`
;;;   - `std/protocols/objects.ss`
;;;   - `reasoning/evolution/wave-window-meter.ss`

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .@ .o .call)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/reasoning/evolution/wave-window-meter
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle)

(include "itf-harness.ss")

(def (jbool st key)
  (if (jref st key) #t #f))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (replay-backward-attack-trace! root)
  (let* ((mtx      (make-completion-fifo-gate 'itf-poo-attack))
         (fd-box   (make-atomic-box 42))
         (rel-cnt  (make-atomic-fxbox 0))
         (steps    (jlist (jref root "steps"))))
    (for-each
      (lambda (step)
        (let* ((st      (jref step "state"))
               (claimed (jint (jref st "fdReleases"))))
          (mesh-daemon-fd-release-once!
            mtx fd-box
            (lambda (_fd)
              (atomic-fxbox-fetch-add! rel-cnt 1 (memory-order acquire-release))))
          (let ((actual (atomic-fxbox-ref rel-cnt (memory-order acquire))))
            (assert-eq! 'backward-attack-fd-releases actual claimed))))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let* ((states     (jlist (jref root "states")))
             (lc         (make-gateway-lifecycle-state "/tmp/itf-pack" 42))
             (mtx        (.@ lc mtx))
             (ver-box    (.@ lc auth-policy-version-box))
             (fd-box     (.@ lc lock-fd-box))
             (dr-box     (.@ lc draining-box))
             (inf-box    (.@ lc inflight-box))
             (dtot-box   (.@ lc drained-total-box))
             (d503-box   (.@ lc drain-503-box))
             (run-box    (.@ lc periodic-running-box))
             (th-box     (.@ lc periodic-thread-box))
             (pol-com-b  (make-atomic-fxbox 0))
             (pol-rej-b  (make-atomic-fxbox 0))
             (fd-rel-b   (make-atomic-fxbox 0))
             (sch-st-b   (make-atomic-fxbox 0))
             (sch-sp-b   (make-atomic-fxbox 0)))
        (atomic-box-set! ver-box 1 'release)
        (atomic-box-set! fd-box 42 'release)
        (let lp ((rest states) (idx 0))
          (when (pair? rest)
            (let* ((cur   (car rest))
                   (op    (jstr cur "lastOp"))
                   (pver  (jint (jref cur "policyVer")))
                   (pcom  (jint (jref cur "policyCommits")))
                   (prej  (jint (jref cur "policyRejects")))
                   (fdo?  (jbool cur "fdOpen"))
                   (fdrel (jint (jref cur "fdReleases")))
                   (drn?  (jbool cur "draining"))
                   (inf   (jint (jref cur "inflight")))
                   (dtot  (jint (jref cur "drainedTotal")))
                   (drej  (jint (jref cur "drainRejects")))
                   (srun? (jbool cur "schedRunning"))
                   (sst   (jint (jref cur "schedStarts")))
                   (ssp   (jint (jref cur "schedStops"))))
              (cond
               ((string=? op "init") (void))
               ((string=? op "policy-commit")
                (let ((ok?
                       (mesh-monotonic-policy-commit!
                         mtx ver-box (+ (atomic-box-ref ver-box 'acquire) 1)
                         (lambda (cur-v)
                           (atomic-box-set! ver-box (+ cur-v 1) 'release)
                           (atomic-fxbox-fetch-add! pol-com-b 1 (memory-order acquire-release))
                           #t)
                         (lambda (_cur-v) #f))))
                  (assert-eq! 'policy-commit-ok ok? #t)))
               ((string=? op "policy-reject-stale")
                (let ((ok?
                       (mesh-monotonic-policy-commit!
                         mtx ver-box (atomic-box-ref ver-box 'acquire)
                         (lambda (_cur-v) #t)
                         (lambda (_cur-v)
                           (atomic-fxbox-fetch-add! pol-rej-b 1 (memory-order acquire-release))
                           #f))))
                  (assert-eq! 'policy-reject-stale ok? #f)))
               ((string=? op "fd-release-ok")
                (let ((closed?
                       (mesh-daemon-fd-release-once!
                         mtx fd-box
                         (lambda (fd)
                           (assert-eq! 'fd-value fd 42)
                           (atomic-fxbox-fetch-add! fd-rel-b 1 (memory-order acquire-release))))))
                  (assert-eq! 'fd-release-first closed? #t)))
               ((string=? op "fd-release-dup")
                (let ((closed?
                       (mesh-daemon-fd-release-once!
                         mtx fd-box
                         (lambda (_fd)
                           (atomic-fxbox-fetch-add! fd-rel-b 1 (memory-order acquire-release))))))
                  (assert-eq! 'fd-release-dup closed? #f)))
               ((string=? op "drain-enter-ok")
                (assert-eq! 'drain-enter-ok (gateway-lifecycle-enter-request! lc) #t))
               ((string=? op "drain-enter-reject")
                (assert-eq! 'drain-enter-reject (gateway-lifecycle-enter-request! lc) #f))
               ((string=? op "drain-leave")
                (gateway-lifecycle-leave-request! lc))
               ((string=? op "drain-begin")
                (gateway-lifecycle-begin-drain! lc))
               ((string=? op "sched-start")
                (let ((started?
                       (mesh-daemon-scheduler-try-start!
                         mtx run-box th-box 1
                         (lambda () (spawn/name 'itf-poo-sched (lambda () 'ok))))))
                  (assert-eq! 'sched-start started? #t)
                  (atomic-fxbox-fetch-add! sch-st-b 1 (memory-order acquire-release))))
               ((string=? op "sched-stop")
                (let ((stopped?
                       (mesh-daemon-scheduler-stop-and-join! mtx run-box th-box 2.0)))
                  (assert-eq! 'sched-stop stopped? #t)
                  (atomic-fxbox-fetch-add! sch-sp-b 1 (memory-order acquire-release))))
               (else (fail! "unknown-op" op)))
              (let-values (((r-drn r-inf r-dtot r-drej)
                            (mesh-drain-snapshot mtx dr-box inf-box dtot-box d503-box)))
                (assert-eq! 'policy-ver (atomic-box-ref ver-box 'acquire) pver)
                (assert-eq! 'policy-commits (atomic-fxbox-ref pol-com-b (memory-order acquire)) pcom)
                (assert-eq! 'policy-rejects (atomic-fxbox-ref pol-rej-b (memory-order acquire)) prej)
                (assert-eq! 'fd-open (>= (atomic-box-ref fd-box 'acquire) 0) fdo?)
                (assert-eq! 'fd-releases (atomic-fxbox-ref fd-rel-b (memory-order acquire)) fdrel)
                (assert-eq! 'draining r-drn drn?)
                (assert-eq! 'inflight r-inf inf)
                (assert-eq! 'drained-total r-dtot dtot)
                (assert-eq! 'drain-rejects r-drej drej)
                (assert-eq! 'sched-running (if (atomic-box-ref run-box 'acquire) #t #f) srun?)
                (assert-eq! 'sched-starts (atomic-fxbox-ref sch-st-b (memory-order acquire)) sst)
                (assert-eq! 'sched-stops (atomic-fxbox-ref sch-sp-b (memory-order acquire)) ssp))
              (lp (cdr rest) (+ idx 1))))
          ;; Clean up any still-running scheduler thread before exiting trace.
          (when (atomic-box-ref run-box 'acquire)
            (mesh-daemon-scheduler-stop-and-join! mtx run-box th-box 2.0)))))))

(def (run-adversarial-probes!)
  ;; Probe 1 (boundary): governor helpers, refcount cache, oneshot gate, seq, COW snapshot, POO snapshot, wave meter
  (let* ((seq (create-mesh-atomic-seq))
         (g   (create-mesh-oneshot-gate))
         (rc  (create-mesh-refcount-cache))
         (cow (create-mesh-cow-snapshot-cell 'itf-cow 'v0))
         (s1  (mesh-atomic-seq-next! seq))
         (s2  (mesh-atomic-seq-next! seq))
         (c1  (mesh-oneshot-gate-try-close! g))
         (c2  (mesh-oneshot-gate-try-close! g))
         (loads (make-atomic-fxbox 0))
         (v1  (mesh-refcount-cache-acquire! rc "k1"
                (lambda () (atomic-fxbox-fetch-add! loads 1 (memory-order acquire-release)) 'val1)))
         (v2  (mesh-refcount-cache-acquire! rc "k1"
                (lambda () (atomic-fxbox-fetch-add! loads 1 (memory-order acquire-release)) 'val2)))
         (st1 (mesh-refcount-cache-stats rc))
         (d1  (mesh-refcount-cache-release! rc "k1"))
         (d2  (mesh-refcount-cache-release! rc "k1"))
         (d3  (mesh-refcount-cache-release! rc "k1"))
         (st2 (mesh-refcount-cache-stats rc))
         (cv1 (mesh-cow-snapshot-update! cow (lambda (_cur _v) (values #t 'v1 'updated)))))
    (assert-eq! 'seq-1 s1 1)
    (assert-eq! 'seq-2 s2 2)
    (assert-eq! 'seq-cur (mesh-atomic-seq-current seq) 2)
    (assert-eq! 'gate-first c1 #t)
    (assert-eq! 'gate-second c2 #f)
    (assert-eq! 'gate-closed (mesh-oneshot-gate-closed? g) #t)
    (assert-eq! 'rc-v1 v1 'val1)
    (assert-eq! 'rc-v2 v2 'val1)
    (assert-eq! 'rc-loads (atomic-fxbox-ref loads (memory-order acquire)) 1)
    (assert-eq! 'rc-hits (cdr (assoc 'hits st1)) 1)
    (assert-eq! 'rc-d1 d1 #f)
    (assert-eq! 'rc-d2 d2 #t)
    (assert-eq! 'rc-d3 d3 #f)
    (assert-eq! 'rc-entries-zero (cdr (assoc 'entries st2)) 0)
    (assert-eq! 'cow-res cv1 'updated)
    (assert-eq! 'cow-val (mesh-cow-snapshot-read cow) 'v1)
    (assert-eq! 'cow-ver-cur (mesh-cow-snapshot-version cow) 2))
  ;; Probe 1b: POO LoweredSnapshotMixin atomic-box slot + wave-window-meter atomic deltas
  (let* ((lower-cnt (make-atomic-fxbox 0))
         (obj (.o %snap-box: (make-atomic-box #f)
                  .lower: (lambda ()
                            (fx+ 1 (atomic-fxbox-fetch-add! lower-cnt 1 (memory-order acquire-release))))))
         (a   (begin (atomic-box-set! (.@ obj %snap-box) 11 'release)
                     (atomic-box-ref (.@ obj %snap-box) 'acquire)))
         (wm  (new-wave-window-meter))
         (_   (wave-meter-record-wave! wm 64 1000))
         (w1  (wave-meter-harvest-window! wm (hash ("hot_pool_dispatch_hits" 10) ("lazy_loads" 2)) 1024 0 #t))
         (w2  (wave-meter-harvest-window! wm (hash ("hot_pool_dispatch_hits" 15) ("lazy_loads" 5)) 1024 0 #t)))
    (assert-eq! 'poo-snap-atomic a 11)
    (assert-true! 'wave-meter-harvest-1 (not (not w1)))
    (assert-true! 'wave-meter-harvest-2 (not (not w2))))
  (emit-refute-probe! "boundary" "global-poo-slot-atomic-cell:governor-refcount-seq-gate-and-poo-slots")

  ;; Probe 2 (concurrency): 8-thread storm on atomic-box fd release once + policy commit + drain
  (let* ((mtx      (make-completion-fifo-gate 'itf-poo-conc))
         (fd-box   (make-atomic-box 99))
         (rel-cnt  (make-atomic-fxbox 0))
         (ver-box  (make-atomic-box 1))
         (dr-box   (make-atomic-box #f))
         (inf-box  (make-atomic-box 0))
         (dtot-box (make-atomic-box 0))
         (drej-box (make-atomic-box 0))
         (threads
          (map (lambda (tid)
                 (spawn/name
                   'itf-poo-storm
                   (lambda ()
                     (mesh-daemon-fd-release-once!
                       mtx fd-box
                       (lambda (_fd)
                         (atomic-fxbox-fetch-add! rel-cnt 1 (memory-order acquire-release))))
                     (mesh-monotonic-policy-commit!
                       mtx ver-box (+ tid 2)
                       (lambda (_cur) (atomic-box-set! ver-box (+ tid 2) 'release) #t)
                       (lambda (_cur) #f))
                     (when (mesh-drain-enter! mtx dr-box inf-box drej-box)
                       (mesh-drain-leave! mtx dr-box inf-box dtot-box)))))
               '(0 1 2 3 4 5 6 7))))
    (for-each (lambda (th) (host-thread-join! th)) threads)
    (assert-eq! 'conc-fd-once (atomic-fxbox-ref rel-cnt (memory-order acquire)) 1)
    (assert-eq! 'conc-fd-cleared (atomic-box-ref fd-box 'acquire) -1)
    (assert-true! 'conc-ver-monotone (>= (atomic-box-ref ver-box 'acquire) 2))
    (assert-eq! 'conc-inflight-zero (atomic-box-ref inf-box 'acquire) 0))
  (emit-refute-probe! "concurrency" "global-poo-slot-atomic-cell:concurrent-fd-swap-policy-and-drain-storm"))

(def (main . args)
  (run-itf-batch! args replay-itf-trace! run-adversarial-probes!))
