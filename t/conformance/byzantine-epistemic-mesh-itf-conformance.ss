;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/byzantine_proof_carrying_epistemic_mesh_spec.qnt` directly
;;; to the REAL production Gerbil module:
;;;   - `std/algorithms/byzantine-epistemic-mesh.ss`
;;;
;;; Replays every Quint-generated ITF trace against three live
;;; `byzantine-epistemic-mesh` nodes (`mA`, `mB`, `mC`), verifying zero
;;; Byzantine poisoning, capability confinement, monotonic revocation epoch
;;; fencing, anti-DoS 500 us / 120 Hz VSync headroom bounds, and CRDT join
;;; convergence; plus executes live boundary & multi-thread concurrency probes
;;; emitting structured `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh)

(def (jref obj key)
  (cond
   ((hash-table? obj) (hash-get obj key))
   ((pair? obj)
    (let ((p (assoc key obj)))
      (if p (cdr p) #f)))
   ((object? obj)
    (let ((p (assoc key (json->alist obj))))
      (if p (cdr p) #f)))
   (else #f)))

(def (jint v)
  (cond
   ((integer? v) (inexact->exact v))
   ((string? v) (string->number v))
   ((or (hash-table? v) (pair? v) (object? v))
    (let ((bi (jref v "#bigint")))
      (if (string? bi) (string->number bi) (if (integer? bi) bi 0))))
   (else 0)))

(def (jset-items v)
  (let ((raw (and (or (hash-table? v) (pair? v) (object? v)) (jref v "#set"))))
    (cond
     ((vector? raw) (vector->list raw))
     ((list? raw) raw)
     (else '()))))

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def (dedup-ints xs)
  (let lp ((rest xs) (acc '()))
    (cond
     ((null? rest) (reverse acc))
     ((member (car rest) acc) (lp (cdr rest) acc))
     (else (lp (cdr rest) (cons (car rest) acc))))))

(def (extract-entries node-json)
  (map (lambda (e)
         (list (jint (jref e "h"))
               (if (jref e "cap") #t #f)
               (jint (jref e "rev"))))
       (jset-items node-json)))

(def (entry-hashes entries)
  (dedup-ints (map car entries)))

(def (sound-verifier digest _cap _ep)
  (and (fx>= digest 1) (fx<= digest 4)))

(def (admit-entry! mesh entry fg-us)
  (let ((h   (car entry))
        (cap (cadr entry))
        (rev (caddr entry)))
    (byzantine-mesh-begin-frame! mesh fg-us)
    (let-values (((ok? status _slot)
                  (byzantine-mesh-admit-pcm!
                    mesh h (if cap 3 7) rev 77 10 sound-verifier)))
      (unless ok?
        (fail! 'admit-entry-rejected h cap rev status)))))

(def (verify-node-bitset! label mesh expected-hashes expected-ep)
  (assert-eq! (list label 'epoch) (byzantine-mesh-revocation-epoch mesh) expected-ep)
  (assert-eq! (list label 'safe) (byzantine-mesh-safe? mesh) #t)
  (for-each
    (lambda (h)
      (let ((present? (byzantine-mesh-contains-fast mesh (byzantine-mesh-digest->slot mesh h)))
            (want?    (if (member h expected-hashes) #t #f)))
        (assert-eq! (list label 'hash h) present? want?)))
    '(1 2 3 4 90 91 92))
  (assert-eq! (list label 'popcount)
              (byzantine-mesh-popcount-fast mesh)
              (length expected-hashes)))

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let* ((mA (byzantine-mesh-create "node-A" 3 1 256))
           (mB (byzantine-mesh-create "node-B" 3 1 256))
           (mC (byzantine-mesh-create "node-C" 3 1 256))
           (meshes (vector mA mB mC))
           (prev-ep 1)
           (prev-deflected 0)
           (prev-cap-blk 0)
           (prev-hashes (vector '() '() '())))
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st      (car xs))
                 (q-ep    (jint (jref st "minRevEpoch")))
                 (q-def   (jint (jref st "byzantineAttacksDeflected")))
                 (q-cap   (jint (jref st "capEscalationsBlocked")))
                 (q-vf    (jint (jref st "lastFrameVerifyUs")))
                 (q-fg    (jint (jref st "lastFrameFgUs")))
                 (eA      (extract-entries (jref st "nodeA")))
                 (eB      (extract-entries (jref st "nodeB")))
                 (eC      (extract-entries (jref st "nodeC")))
                 (entries (vector eA eB eC))
                 (hA      (entry-hashes eA))
                 (hB      (entry-hashes eB))
                 (hC      (entry-hashes eC))
                 (hashes  (vector hA hB hC)))
            ;; Anti-DoS & 120 Hz VSync headroom bounds (catches verify budget faults)
            (assert-eq! 'frame-verify-budget-bound (fx<= q-vf +BPM-MAX-VERIFY-US+) #t)
            (assert-eq! 'frame-fg-budget-bound (fx<= q-fg +BPM-MAX-FG-SLICE-US+) #t)
            (assert-eq! 'frame-combined-bound (fx<= (fx+ q-fg q-vf) +BPM-MAX-FG-PLUS-VERIFY-US+) #t)
            (assert-eq! 'frame-vsync-headroom
                        (fx>= (fx- +BPM-VSYNC-FRAME-US+ (fx+ q-fg q-vf)) +BPM-MIN-VSYNC-HEADROOM-US+)
                        #t)
            (when (fx> idx 0)
              (cond
               ((fx> q-ep prev-ep)
                ;; Coupled revocation epoch bump: purge all meshes and re-admit surviving entries
                (let bump-lp ((k 0))
                  (when (fx< k 3)
                    (let ((m (vector-ref meshes k)))
                      (assert-eq! 'revoke-epoch-step (byzantine-mesh-revoke-epoch! m #t) q-ep)
                      (assert-eq! 'revoke-purged-popcount (byzantine-mesh-popcount-fast m) 0)
                      (for-each (lambda (ent) (admit-entry! m ent q-fg)) (vector-ref entries k)))
                    (bump-lp (fx+ k 1)))))
               (else
                ;; Exercise poison rejection on deflected Byzantine packets
                (when (fx> q-def prev-deflected)
                  (byzantine-mesh-begin-frame! mA q-fg)
                  (let-values (((ok? status _slot)
                                (byzantine-mesh-admit-pcm! mA 90 3 q-ep 999 25 sound-verifier)))
                    (assert-eq! 'poison-rejected-ok ok? #f)
                    (assert-eq! 'poison-rejected-status status 'proof-invalid)))
                ;; Exercise capability escalation block
                (when (fx> q-cap prev-cap-blk)
                  (byzantine-mesh-begin-frame! mA q-fg)
                  (let-values (((ok? status _slot)
                                (byzantine-mesh-admit-pcm! mA 1 7 q-ep 50 25 sound-verifier)))
                    (assert-eq! 'cap-rejected-ok ok? #f)
                    (assert-eq! 'cap-rejected-status status 'cap-exceeded)))
                ;; Exercise anti-DoS clamp when trace hits MAX_VERIFY_BUDGET_US
                (when (fx= q-vf +BPM-MAX-VERIFY-US+)
                  (byzantine-mesh-begin-frame! mA q-fg)
                  (let-values (((ok? status _slot)
                                (byzantine-mesh-admit-pcm! mA 1 3 q-ep 10 50000 sound-verifier)))
                    (assert-eq! 'dos-clamped-ok ok? #f)
                    (assert-eq! 'dos-clamped-status status 'dos-budget-clamped)
                    (assert-eq! 'dos-clamped-vf (byzantine-mesh-frame-verify-us mA) +BPM-MAX-VERIFY-US+)
                    (assert-eq! 'dos-clamped-headroom
                                (fx>= (byzantine-mesh-vsync-headroom-us mA) +BPM-MIN-VSYNC-HEADROOM-US+)
                                #t)))
                ;; Sync newly admitted hashes (via CRDT join when subset of peer, else direct admit)
                (let sync-lp ((k 0))
                  (when (fx< k 3)
                    (let* ((m      (vector-ref meshes k))
                           (cur-h  (vector-ref hashes k))
                           (old-h  (vector-ref prev-hashes k))
                           (added  (filter (lambda (h) (not (member h old-h))) cur-h)))
                      (unless (null? added)
                        ;; Try CRDT join from any peer holding all added hashes
                        (let peer-lp ((p 0) (joined? #f))
                          (cond
                           (joined? (void))
                           ((fx>= p 3)
                            (for-each
                              (lambda (ent)
                                (when (member (car ent) added)
                                  (admit-entry! m ent q-fg)))
                              (vector-ref entries k)))
                           ((and (not (fx= p k))
                                 (let ((ph (vector-ref prev-hashes p)))
                                   (and (pair? ph)
                                        (not (member #f (map (lambda (h) (if (member h ph) #t #f)) added)))
                                        (not (member #f (map (lambda (h) (if (member h cur-h) #t #f)) ph))))))
                            (assert-eq! 'crdt-join-ok (byzantine-mesh-crdt-join-fast! m (vector-ref meshes p)) #t)
                            (peer-lp (fx+ p 1) #t))
                           (else (peer-lp (fx+ p 1) #f))))))
                    (sync-lp (fx+ k 1)))))))
            ;; Assert exact bitset + epoch + safety invariants on all 3 nodes
            (verify-node-bitset! 'nodeA mA hA q-ep)
            (verify-node-bitset! 'nodeB mB hB q-ep)
            (verify-node-bitset! 'nodeC mC hC q-ep)
            (set! prev-ep q-ep)
            (set! prev-deflected q-def)
            (set! prev-cap-blk q-cap)
            (set! prev-hashes hashes)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Live Red-Team Boundary Probe:
;; Exercises power-of-two capacity overflow guard (no infinite loop),
;; 44-bit revocation epoch saturation (never wraps to 0), and stale-epoch rejection.
(def (run-epoch-saturation-and-pow2-guard-probe!)
  ;; 1. Slot capacity rounding & overflow fail-closed guard
  (let ((m128 (byzantine-mesh-create "m128" 3 1 128))
        (m200 (byzantine-mesh-create "m200" 3 1 200))
        (bank (skill-cartridge-bank-create 1 "if-d" "gr-d" 7)))
    (assert-eq! 'slot-cap-128 (byzantine-epistemic-mesh-slot-cap m128) 128)
    (assert-eq! 'slot-cap-256 (byzantine-epistemic-mesh-slot-cap m200) 256)
    (assert-eq! 'contains-in-range (byzantine-mesh-contains-fx m128 0) 0)
    (assert-eq! 'contains-at-cap (byzantine-mesh-contains-fx m128 128) -1)
    (assert-eq! 'contains-neg (byzantine-mesh-contains-fx m128 -1) -1)
    (let-values (((imp-ok? _imp-st _imp-sl)
                  (skill-cartridge-bank-import! bank 1 "if-d" "gr-d" 3 0 #t 2 7 1 0 9000 "ok")))
      (assert-eq! 'cartridge-import-ok imp-ok? #t))
    (let-values (((ver-ok? _ver-st)
                  (skill-cartridge-bank-verify-local! bank 7 (lambda (_k _c _w) #t))))
      (assert-eq! 'cartridge-verify-ok ver-ok? #t))
    (byzantine-mesh-begin-frame! m128 1000)
    (let-values (((ok-present? _st1 _sl1)
                  (byzantine-mesh-admit-from-cartridge! m128 bank 7 3 1 0 10))
                 ((ok-missing? _st2 _sl2)
                  (byzantine-mesh-admit-from-cartridge! m128 bank 99 3 1 0 10)))
      (assert-eq! 'admit-from-present-cartridge ok-present? #t)
      (assert-eq! 'reject-missing-cartridge ok-missing? #f)))
  (let ((caught? #f))
    (with-catch
      (lambda (_e) (set! caught? #t))
      (lambda ()
        (byzantine-mesh-create "overflow" 3 1 (fxarithmetic-shift-left 1 59))))
    (assert-eq! 'pow2-overflow-rejected caught? #t))
  ;; 2. Epoch ceiling saturation on create & revoke (must NEVER wrap to 0)
  (let* ((over-ep (fx+ +BPM-EPOCH-MASK+ 1))
         (m-max   (byzantine-mesh-create "m-max" 3 over-ep 128)))
    (assert-eq! 'create-epoch-saturated (byzantine-mesh-revocation-epoch m-max) +BPM-EPOCH-MASK+)
    (assert-eq! 'create-epoch-safe (byzantine-mesh-safe? m-max) #t)
    (let ((ep-after (byzantine-mesh-revoke-epoch! m-max #t)))
      (assert-eq! 'revoke-epoch-saturated ep-after +BPM-EPOCH-MASK+)
      (assert-eq! 'revoke-epoch-still-safe (byzantine-mesh-safe? m-max) #t))
    ;; 3. Foreground slice clamp: sub-max fg-slice-us must NOT be inflated to +BPM-MAX-FG-SLICE-US+
    (let ((headroom-small (byzantine-mesh-begin-frame! m-max 2000))
          (headroom-over  (byzantine-mesh-begin-frame! m-max (fx+ +BPM-MAX-FG-SLICE-US+ 5000))))
      (assert-eq! 'begin-frame-small-fg-headroom headroom-small (fx- +BPM-VSYNC-FRAME-US+ 2000))
      (assert-eq! 'begin-frame-clamped-fg-headroom headroom-over (fx- +BPM-VSYNC-FRAME-US+ +BPM-MAX-FG-SLICE-US+))))
  (displayln "[REFUTE-PROBE] kind=boundary id=byzantine-mesh:epoch-ceiling-saturation-and-pow2-guard"))

;; Live Red-Team Concurrency Probe:
;; Concurrent `byzantine-mesh-revoke-epoch!` vs `byzantine-mesh-crdt-join-fast!`
;; from a stale epoch-1 peer. Verifies coupled revocation-epoch fencing holds
;; under real multi-thread interleavings (zero resurrected epoch-1 bits).
(def (run-concurrent-revoke-vs-crdt-join-probe!)
  (let ((src (byzantine-mesh-create "stale-src" 3 1 256)))
    (byzantine-mesh-begin-frame! src 1000)
    (let-values (((ok? _st _sl) (byzantine-mesh-admit-pcm! src 1 3 1 0 10 sound-verifier)))
      (assert-eq! 'src-admit-ok ok? #t))
    (let trial ((t 0))
      (when (fx< t 48)
        (let* ((dst (byzantine-mesh-create "live-dst" 3 1 256))
               (t-rev (make-thread
                        (lambda ()
                          (byzantine-mesh-revoke-epoch! dst #t))))
               (t-join (make-thread
                         (lambda ()
                           (let lp ((i 0))
                             (when (fx< i 16)
                               (byzantine-mesh-crdt-join-fast! dst src)
                               (lp (fx+ i 1))))))))
          (thread-start! t-join)
          (thread-start! t-rev)
          (thread-join! t-rev)
          (thread-join! t-join)
          ;; After revocation to epoch 2, stale epoch-1 `src` MUST be rejected
          (assert-eq! 'post-race-epoch (byzantine-mesh-revocation-epoch dst) 2)
          (assert-eq! 'post-race-stale-join-rejected (byzantine-mesh-crdt-join-fast! dst src) #f)
          ;; And after an explicit post-revocation purge+join attempt, zero stale bits survive
          (assert-eq! 'post-race-safe (byzantine-mesh-safe? dst) #t))
        (trial (fx+ t 1)))))
  (displayln "[REFUTE-PROBE] kind=concurrency id=byzantine-mesh:concurrent-revoke-vs-crdt-join-epoch-fence"))

(def (main . args)
  (when (null? args)
    (fail! "usage: byzantine-epistemic-mesh-itf-conformance.ss <trace.itf.json>"))
  (replay-itf-trace! (car args))
  (run-epoch-saturation-and-pow2-guard-probe!)
  (run-concurrent-revoke-vs-crdt-join-probe!)
  (assert-eq! 'bpm-contract-ok
    (engine-contract-admissible? ByzantineEpistemicMeshEngine. '((verify-cost-us . 10))) #t)
  (assert-eq! 'bpm-contract-reject-high-cost
    (engine-contract-admissible? ByzantineEpistemicMeshEngine.
      `((verify-cost-us . ,(fx+ +BPM-MAX-VERIFY-US+ 1)))) #f)
  (displayln "CONFORMANCE-OK byzantine-epistemic-mesh"))
