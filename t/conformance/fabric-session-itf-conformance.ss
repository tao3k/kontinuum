;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Anti-Confirmation-Bias ITF Differential Conformance Oracle:
;;; Replays concrete Quint ITF JSON trajectories generated from
;;; `dev/proofs/quint/emmu_kv_fabric_session_spec.qnt`
;;; directly against REAL production Gerbil Scheme modules:
;;;   - `:tao3k/kontinuum/std/lease/profile-bundle`
;;;   - `:tao3k/kontinuum/runtime/emmu-kv/still-arena-ops`
;;;   - `:tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops`
;;;   - `:tao3k/kontinuum/runtime/emmu-kv/spec-memo-index`
;;;   - `:tao3k/kontinuum/runtime/emmu-kv/epoch-continuation-ring`

(import :std/os/pid
        :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+ +u32-mask+ fnv64-mix-u32)
        :tao3k/kontinuum/std/lease/profile-bundle
        :tao3k/kontinuum/runtime/emmu-kv/still-arena-ops
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/runtime/emmu-kv/spec-memo-index
        :tao3k/kontinuum/runtime/emmu-kv/epoch-continuation-ring)

(def +pb-magic+             #x4B50424E)
(def +pb-version+           1)
(def +rp-magic+             #x4B52504C)
(def +rp-version+           1)
(def +rp-wire-words+        14)
(def +rp-flag-require-poo+  4)
(def +rp-flag-require-0ulp+ 8)

(def (jref obj key (default #f))
  (let* ((al (if (pair? obj) obj (json->alist obj)))
         (p  (assoc key al)))
    (if p (cdr p) default)))

(def (itf-int x)
  (cond
    ((integer? x) x)
    ((or (pair? x) (object? x))
     (let ((bi (jref x "#bigint" #f)))
       (if bi (string->number bi) (error "Unexpected ITF int object" x))))
    (else (error "Expected ITF int" x))))

(def (rm-rf! path)
  (when (with-catch (lambda (_) #f) (lambda () (and (file-info path #f) #t)))
    (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" path)))))
      (process-status p)
      (close-port p))))

(def (fnv64-mix-u64 h v)
  (let* ((lo (bitwise-and v +u32-mask+))
         (hi (bitwise-and (arithmetic-shift v -32) +u32-mask+)))
    (fnv64-mix-u32 (fnv64-mix-u32 h lo) hi)))

(def (mk-valid-policy-u32)
  (let ((v (make-u32vector +rp-wire-words+ 0)))
    (u32vector-set! v 4 8)    ; spec-win <= 16
    (u32vector-set! v 5 64)   ; prefill-ch in [32, 16384]
    (u32vector-set! v 7 60)   ; soft-pct >= 50
    (u32vector-set! v 8 80)   ; hard-pct > soft-pct
    (u32vector-set! v 9 95)   ; crit-pct > hard-pct, <= 100
    (u32vector-set! v 11 (bitwise-ior +rp-flag-require-poo+ +rp-flag-require-0ulp+))
    (u32vector-set! v 12 4)   ; workers in [1, 64]
    v))

(def (policy-digest-fnv64 pol)
  (let ((h (fnv64-mix-u32 (fnv64-mix-u32 +fnv64-offset+ +rp-magic+) +rp-version+)))
    (let lp ((i 0) (acc h))
      (if (fx>= i +rp-wire-words+)
        (if (= acc 0) 1 acc)
        (lp (fx+ i 1) (fnv64-mix-u32 acc (u32vector-ref pol i)))))))

(def (bundle-digest-fnv64 wbt plan kdt pol req0?)
  (let* ((h (fnv64-mix-u32 (fnv64-mix-u32 +fnv64-offset+ +pb-magic+) +pb-version+))
         (h (fnv64-mix-u64 h wbt))
         (h (fnv64-mix-u64 h plan))
         (h (fnv64-mix-u64 h kdt))
         (h (fnv64-mix-u64 h pol))
         (h (fnv64-mix-u32 h (if req0? 1 0))))
    (if (= h 0) 1 h)))

(def (install-valid-bundle! gen)
  (let* ((kdt   (make-u32vector 16 1))
         (pol   (mk-valid-policy-u32))
         (pol-d (policy-digest-fnv64 pol))
         (wbt-d (+ 1000 gen))
         (pln-d (+ 2000 gen))
         (kdt-d (+ 3000 gen))
         (bun-d (bundle-digest-fnv64 wbt-d pln-d kdt-d pol-d #t)))
    (profile-bundle-install-atomic-u32!
      kdt 2 32768 pol +rp-wire-words+ 1 gen
      wbt-d pln-d kdt-d pol-d bun-d)))

(def (file-exists-lstat? path)
  (with-catch (lambda (_) #f) (lambda () (and (file-info path #f) #t))))

(def (probe-atomic-close-fence-and-security! tmp-dir)
  ;; Probe 1: Bug #4 regression guard (preemption window after atomic closed-b = 1)
  (let* ((r  (epoch-ring-create 16))
         (cb (epoch-ring-closed-b r)))
    (atomic-fxbox-swap! cb 1 (memory-order acquire-release))
    (unless (epoch-ring-destroyed? r)
      (error "Atomic close probe: ring must report destroyed"))
    (unless (fx= (epoch-ring-fence-epoch! r) 0)
      (error "Atomic close probe: fence-epoch! mutated destroyed ring"))
    (unless (fx= (epoch-ring-enqueue! r 1 2 3) 0)
      (error "Atomic close probe: enqueue! admitted into destroyed ring"))
    (unless (fx= (epoch-ring-current-epoch r) 0)
      (error "Atomic close probe: current-epoch returned non-zero on destroyed ring")))
  (let ((idx  (smt-index-create 8 16))
        (toks (u32vector 10 20 30 40 50 60))
        (out6 (make-u64vector 6 0)))
    (atomic-fxbox-swap! (smt-direct-index-closed-b idx) 1 (memory-order acquire-release))
    (unless (smt-index-closed-check? idx)
      (error "Atomic close probe: memo must report closed"))
    (unless (fx= (smt-index-record! idx 1 0 0 1 toks 6) 0)
      (error "Atomic close probe: smt-index-record! mutated closed index"))
    (unless (fx= (smt-index-stats idx out6) 0)
      (error "Atomic close probe: smt-index-stats succeeded on closed index")))
  ;; Probe 2: No-follow symlink rejection + exact-integer epoch guard
  (let ((sym-path (string-append tmp-dir "/epoch-sym.bin"))
        (reg-path (string-append tmp-dir "/epoch-probe.bin")))
    (create-symbolic-link "/nonexistent/kontinuum-target" sym-path)
    (unless (fx= (epoch-ledger-read sym-path) -1)
      (error "Symlink epoch probe: read must reject dangling symlink"))
    (unless (fx= (epoch-ledger-persist! sym-path 10) -1)
      (error "Symlink epoch probe: persist must reject dangling symlink"))
    (unless (fx= (epoch-ledger-persist! reg-path 5.0) -1)
      (error "Epoch probe: persist must reject inexact float epoch")))
  ;; Probe 3: Live stripe-locked still-arena atomic-u64, shard filename sanitizer,
  ;; speculative memo graft/retract validity, and open epoch-ring u64 enqueue guards.
  (let ((aout (make-u64vector 2 0)))
    (unless (fx= (still-arena-open "" 16384 2 aout) 1)
      (error "Arena probe: mode-2 open failed"))
    (let ((addr (u64vector-ref aout 0))
          (sz   (u64vector-ref aout 1)))
      (unwind-protect
        (begin
          (still-arena-atomic-u64 addr 0 1 0 42)
          (unless (= (still-arena-atomic-u64 addr 0 0 0 0) 42)
            (error "Arena probe: atomic-u64 stripe store/load mismatch")))
        (still-arena-close addr sz "" 0))))
  (unless (and (fx= (container-check-st-shard-name "model-00001-of-00002.safetensors") 1)
               (fx= (container-check-st-shard-name ".hidden.safetensors") 0)
               (fx= (container-check-st-shard-name "../escape.safetensors") 0)
               (fx= (container-check-st-shard-name "dir/escape.safetensors") 0)
               (fx= (container-check-st-shard-name "bad..shard.safetensors") 0)
               (fx= (container-check-st-shard-name (make-string 250 #\a)) 0))
    (error "Container probe: shard filename safety validator failed"))
  (let ((idx2  (smt-index-create 8 16))
        (toks  (u32vector 11 12 13 14 15 16))
        (tail4 (u32vector 11 12 13 14))
        (out   (make-u32vector 4 0)))
    (unwind-protect
      (begin
        (unless (fx= (smt-index-record! idx2 1 0 0 5 toks 6) 1)
          (error "Memo probe: valid record rejected"))
        (unless (fx= (smt-index-record! idx2 (+ #xFFFFFFFFFFFFFFFF 1) 0 0 5 toks 6) 0)
          (error "Memo probe: u64 overflow model-digest accepted"))
        (unless (fx= (smt-index-graft! idx2 1 0 tail4 2 out) 2)
          (error "Memo probe: valid graft missed"))
        (smt-index-retract! idx2 0 4)
        (unless (fx= (smt-index-graft! idx2 1 0 tail4 2 out) 0)
          (error "Memo probe: retracted kt trace still grafted")))
      (smt-index-destroy! idx2)))
  (let ((r2 (epoch-ring-create 16)))
    (unwind-protect
      (begin
        (unless (fx= (epoch-ring-enqueue! r2 1 2 3) 1)
          (error "Ring probe: open enqueue failed"))
        (unless (fx= (epoch-ring-enqueue! r2 (+ #xFFFFFFFFFFFFFFFF 1) 2 3) 0)
          (error "Ring probe: u64 overflow opcode accepted")))
      (epoch-ring-destroy! r2))))

(def (replay-itf-trace! path)
  (let* ((doc    (call-with-input-file path read-json))
         (states (jref doc "states" '()))
         (tmp    (string-append "/tmp/kont-itf-fabric-"
                                (number->string (getpid)) "-"
                                (number->string (inexact->exact (floor (* 1000000 (time->seconds (current-time)))))))))
    (when (null? states)
      (error "Empty ITF trace" path))
    (create-directory tmp)
    (unwind-protect
      (begin
        (profile-bundle-reset!)
        (let* ((arena-path (string-append tmp "/owned-arena.bin"))
               (wrong-path (string-append tmp "/unowned-arena.bin"))
               (epoch-path (string-append tmp "/epoch-ledger.bin"))
               (out2       (make-u64vector 2 0))
               (open-rc    (still-arena-open arena-path 16384 1 out2))
               (arena-addr (u64vector-ref out2 0))
               (arena-sz   (u64vector-ref out2 1))
               (memo       (smt-index-create 64 16))
               (ring       (epoch-ring-create 32))
               (stats6     (make-u64vector 6 0))
               (active-slot -1)
               (prev-open? #t)
               (prev-unlinks 0)
               (prev-max-gen 0)
               (prev-active-gen 0)
               (prev-can-rb? #f)
               (prev-act-tix 0)
               (prev-inact-tix 0)
               (prev-epoch 0)
               (prev-memo-closed? #f)
               (prev-memo-live 0)
               (prev-ring-closed? #f)
               (prev-ring-epoch 1)
               (trace-seq 1))
          (unless (and (fx= open-rc 1) (still-arena-slot-open? arena-addr))
            (error "Failed to open file-backed still-arena"))
          (unwind-protect
            (let lp ((idx 0) (rest states))
              (when (pair? rest)
                (let* ((st             (car rest))
                       (arena-open?    (jref st "arenaOpen"))
                       (arena-unlinks  (itf-int (jref st "arenaUnlinks")))
                       (b-has-active?  (jref st "bundleHasActive"))
                       (b-active-gen   (itf-int (jref st "bundleActiveGen")))
                       (b-prev-gen     (itf-int (jref st "bundlePrevGen")))
                       (b-max-gen      (itf-int (jref st "bundleMaxGen")))
                       (b-can-rb?      (jref st "bundleCanRollback"))
                       (b-act-tix      (itf-int (jref st "bundleActiveTickets")))
                       (b-inact-tix    (itf-int (jref st "bundleInactiveTickets")))
                       (disk-epoch     (itf-int (jref st "diskEpoch")))
                       (memo-closed?   (jref st "memoClosed"))
                       (memo-live      (itf-int (jref st "memoLiveTraces")))
                       (ring-closed?   (jref st "ringClosed"))
                       (ring-epoch     (itf-int (jref st "ringEpoch"))))
                  ;; 1. Ownership-verified exact-once arena close
                  (when (and prev-open? (not arena-open?))
                    (let ((did-unlink? (fx> arena-unlinks prev-unlinks)))
                      (still-arena-close
                        arena-addr arena-sz (if did-unlink? arena-path wrong-path) 1)
                      (when (still-arena-slot-open? arena-addr)
                        (error "Arena still open after close" idx))
                      (if did-unlink?
                        (when (file-exists-lstat? arena-path)
                          (error "Owned arena file not unlinked on matching close" idx))
                        (unless (file-exists-lstat? arena-path)
                          (error "Owned arena file erroneously unlinked on mismatched path" idx)))
                      ;; Idempotent second close must never unlink a mismatched file
                      (still-arena-close arena-addr arena-sz arena-path 1)))

                  ;; 2. Monotonic high-water profile bundle install / rollback / tickets
                  (cond
                    ((fx> b-max-gen prev-max-gen)
                     (let ((rc (install-valid-bundle! b-max-gen)))
                       (unless (fx= rc 1)
                         (error "Real profile-bundle rejected spec-admitted install"
                                idx b-max-gen prev-max-gen prev-inact-tix))
                       (set! active-slot (if (fx= active-slot 0) 1 0))))
                    ((and prev-can-rb? (not b-can-rb?) (not (fx= b-active-gen prev-active-gen)))
                     (let ((rc (profile-bundle-rollback!)))
                       (unless (fx= rc 1)
                         (error "Real profile-bundle rejected spec-admitted rollback" idx))
                       (set! active-slot (if (fx= active-slot 0) 1 0))
                       ;; Non-resurrecting: second rollback and replay of max-gen must fail
                       (unless (fx= (profile-bundle-rollback!) 0)
                         (error "Second rollback erroneously succeeded" idx))
                       (unless (fx= (install-valid-bundle! b-max-gen) 0)
                         (error "Replay of previous max-gen erroneously succeeded" idx))))
                    ((and (fx= b-max-gen prev-max-gen) (fx> b-act-tix prev-act-tix))
                     (let ((slot (profile-bundle-acquire-ticket!)))
                       (unless (fx= slot active-slot)
                         (error "Acquire ticket slot mismatch" idx slot active-slot))))
                    ((and (fx= b-max-gen prev-max-gen) (fx< b-act-tix prev-act-tix))
                     (profile-bundle-release-ticket! active-slot))
                    ((and (fx= b-max-gen prev-max-gen) (fx< b-inact-tix prev-inact-tix))
                     (let ((inact-slot (if (fx= active-slot 0) 1 0)))
                       (profile-bundle-release-ticket! inact-slot))))

                  (let ((real-gen (profile-bundle-active-generation)))
                    (unless (fx= real-gen (if b-has-active? b-active-gen 0))
                      (error "Bundle generation divergence" idx real-gen b-active-gen b-has-active?)))
                  (when (fx>= active-slot 0)
                    (let* ((inact-slot (if (fx= active-slot 0) 1 0))
                           (real-act   (profile-bundle-ticket-count active-slot))
                           (real-inact (profile-bundle-ticket-count inact-slot)))
                      (unless (and (fx= real-act b-act-tix) (fx= real-inact b-inact-tix))
                        (error "Bundle ticket count divergence"
                               idx real-act b-act-tix real-inact b-inact-tix))
                      ;; Straggler ticket on inactive slot must block overwriting install
                      (when (fx> b-inact-tix 0)
                        (unless (fx= (install-valid-bundle! (fx+ b-max-gen 100)) 0)
                          (error "Install bypassed pinned inactive-slot ticket" idx)))))

                  ;; 3. Serialized monotonic epoch ledger
                  (when (fx> disk-epoch prev-epoch)
                    (let ((rc (epoch-ledger-persist! epoch-path disk-epoch)))
                      (unless (= rc disk-epoch)
                        (error "Epoch persist rejected monotonic increase" idx rc disk-epoch)))
                    (let ((rd (epoch-ledger-read epoch-path)))
                      (unless (= rd disk-epoch)
                        (error "Epoch read mismatch" idx rd disk-epoch)))
                    (unless (fx= (epoch-ledger-persist! epoch-path disk-epoch) -2)
                      (error "Epoch persist failed to reject non-monotonic replay" idx disk-epoch)))

                  ;; 4. Speculative memo index record / exact-once destroy
                  (when (and (not memo-closed?) (fx> memo-live prev-memo-live))
                    (let ((toks (u32vector trace-seq (fx+ trace-seq 1) (fx+ trace-seq 2)
                                           (fx+ trace-seq 3) (fx+ trace-seq 4) (fx+ trace-seq 5))))
                      (set! trace-seq (fx+ trace-seq 10))
                      (let ((rc (smt-index-record! memo 1 0 0 1 toks 6)))
                        (unless (fx= rc 1)
                          (error "smt-index-record! failed on open memo" idx rc)))))
                  (when (and (not prev-memo-closed?) memo-closed?)
                    (smt-index-destroy! memo)
                    (smt-index-destroy! memo) ; idempotent
                    (unless (smt-index-closed-check? memo)
                      (error "Memo not closed after destroy" idx))
                    (unless (fx= (smt-index-record! memo 1 0 0 1 (u32vector 1 2 3 4 5 6) 6) 0)
                      (error "Closed memo accepted record" idx)))
                  (unless memo-closed?
                    (smt-index-stats memo stats6)
                    (unless (= (u64vector-ref stats6 0) memo-live)
                      (error "Memo live-traces divergence" idx (u64vector-ref stats6 0) memo-live)))

                  ;; 5. Epoch continuation ring fence / exact-once destroy
                  (when (and (not ring-closed?) (fx> ring-epoch prev-ring-epoch))
                    (let ((next-ep (epoch-ring-fence-epoch! ring)))
                      (unless (= next-ep ring-epoch)
                        (error "Ring fence-epoch divergence" idx next-ep ring-epoch))))
                  (when (and (not prev-ring-closed?) ring-closed?)
                    (epoch-ring-destroy! ring)
                    (epoch-ring-destroy! ring) ; idempotent
                    (unless (epoch-ring-destroyed? ring)
                      (error "Ring not destroyed after destroy" idx))
                    (unless (fx= (epoch-ring-fence-epoch! ring) 0)
                      (error "Destroyed ring allowed fence-epoch!" idx)))
                  (unless ring-closed?
                    (unless (= (epoch-ring-current-epoch ring) ring-epoch)
                      (error "Ring current-epoch divergence" idx (epoch-ring-current-epoch ring) ring-epoch)))

                  ;; Verify key model invariants match real state
                  (when (fx< b-max-gen b-active-gen)
                    (error "Model violated bundleActiveGen <= bundleMaxGen" idx b-active-gen b-max-gen))
                  (when (and b-can-rb? (not (and b-has-active? (fx> b-prev-gen 0))))
                    (error "Model violated bundleCanRollback precondition" idx))

                  (set! prev-open? arena-open?)
                  (set! prev-unlinks arena-unlinks)
                  (set! prev-max-gen b-max-gen)
                  (set! prev-active-gen b-active-gen)
                  (set! prev-can-rb? b-can-rb?)
                  (set! prev-act-tix b-act-tix)
                  (set! prev-inact-tix b-inact-tix)
                  (set! prev-epoch disk-epoch)
                  (set! prev-memo-closed? memo-closed?)
                  (set! prev-memo-live memo-live)
                  (set! prev-ring-closed? ring-closed?)
                  (set! prev-ring-epoch ring-epoch)
                  (lp (fx+ idx 1) (cdr rest)))))
            (begin
              (when (still-arena-slot-open? arena-addr)
                (still-arena-close arena-addr arena-sz arena-path 1))
              (smt-index-destroy! memo)
              (epoch-ring-destroy! ring)
              (profile-bundle-reset!)))
          (probe-atomic-close-fence-and-security! tmp)
          ;; Direct boundary & POO contract checks across all 5 bound fabric modules
          (let ((ep-path (string-append tmp "/epoch-regress-probe.bin"))
                (m2      (smt-index-create 16 8))
                (out2    (make-u64vector 2 0))
                (out6    (make-u64vector 6 0)))
            (unwind-protect
              (begin
                (unless (and (fx= (profile-bundle-ticket-count -1) 0)
                             (begin (profile-bundle-reset!)
                                    (fx= (install-valid-bundle! 1) 1)
                                    (fx= (install-valid-bundle! 2) 1))
                             (let ((sl (profile-bundle-acquire-ticket!)))
                               (and (fx= sl 1)
                                    (fx= (profile-bundle-ticket-count 1) 1)
                                    (begin (profile-bundle-release-ticket! 1)
                                           (profile-bundle-reset!)
                                           #t))))
                  (error "CONFORMANCE_PB_SLOT_TICKET_GUARD"))
                (unless (and (engine-contract-admissible? StillArenaEngine. '((arena-bytes . 16384)))
                             (not (engine-contract-admissible? StillArenaEngine.
                                    '((arena-bytes . 999999999999)))))
                  (error "CONFORMANCE_STILL_ARENA_CONTRACT"))
                (unless (and (= (epoch-ledger-persist! ep-path 5) 5)
                             (= (epoch-ledger-persist! ep-path 5) -2)
                             (= (epoch-ledger-persist! ep-path 4) -2))
                  (error "CONFORMANCE_EPOCH_REGRESSION_NOT_REJECTED"))
                (unless (and (fx= (smt-index-stats m2 out2) 0)
                             (fx= (smt-index-stats m2 out6) 1))
                  (error "CONFORMANCE_SMT_STATS_OUTLEN_GUARD"))
                ;; Kill profile-bundle undersized policy wire vector guard (`pol-u32 < +rp-wire-words+`)
                (let ((kdt16 (make-u32vector 16 1))
                      (short-pol (make-u32vector 4 0)))
                  (unless (fx= (profile-bundle-install-atomic-u32!
                                 kdt16 2 32768 short-pol +rp-wire-words+ 1 9 1 2 3 4 5)
                               0)
                    (error "CONFORMANCE_PB_SHORT_POL_NOT_REJECTED")))
                ;; Kill container-lineage-ops undersized page-table guard & `plas-step-arrays!` `eff-cap` clamp
                (let ((pt-short (make-s32vector 2 0))
                      (pos2     (u32vector 16 16))
                      (rows512  (make-u32vector 512 0))
                      (sh64     (make-u32vector 64 0))
                      (meta3    (make-u64vector 3 0))
                      (act3     (s32vector 1 1 1))
                      (pid3     (u32vector 10 20 30))
                      (att3     (u32vector 1 2 3))
                      (rem3     (u32vector 4 4 4))
                      (arr3     (u64vector 1 2 3))
                      (out-cap2 (make-u32vector 2 0)))
                  (unless (fx= (lineage-build-plan-flat! pt-short pos2 2 4 16 rows512 sh64 meta3) 0)
                    (error "CONFORMANCE_LINEAGE_SHORT_PT_NOT_REJECTED"))
                  (unless (fx= (plas-step-arrays! 3 act3 pid3 att3 rem3 arr3 3 1 out-cap2 0 8) 2)
                    (error "CONFORMANCE_PLAS_EFF_CAP_CLAMP_FAILED")))
                ;; Kill spec-memo-index overlong `len` guard & undersized `out-masks` guard
                (let ((toks5   (u32vector 1 2 3 4 5))
                      (tails8  (make-u32vector 8 1))
                      (otoks8  (make-u32vector 8 0))
                      (olens2  (make-u32vector 2 0))
                      (omask1  (make-u64vector 1 0)))
                  (unless (fx= (smt-index-record! m2 77 0 0 1 toks5 8) 0)
                    (error "CONFORMANCE_SMT_OVERLONG_LEN_NOT_REJECTED"))
                  (unless (fx= (smt-index-h21-compact-batch! m2 77 0 tails8 #f #f 0 2 4 otoks8 olens2 omask1) 0)
                    (error "CONFORMANCE_SMT_SHORT_OUT_MASKS_NOT_REJECTED")))
                (unless (fx> (epoch-ring-bench 4) 0)
                  (error "CONFORMANCE_EPOCH_RING_BENCH_ZERO")))
              (smt-index-destroy! m2)))
          (displayln "[REFUTE-PROBE] kind=concurrency id=fabric-session:atomic-close-fence-barrier")
          (displayln "ITF_CONFORMANCE_OK subsystem=emmu-kv-fabric-session states=" (length states))))
      (rm-rf! tmp))))

(def (main . args)
  (when (null? args)
    (error "Usage: fabric-session-itf-conformance.ss <trace.itf.json>"))
  (replay-itf-trace! (car args)))
