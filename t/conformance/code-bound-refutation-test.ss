;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/t/conformance/code-bound-refutation-test`
;;; File: `t/conformance/code-bound-refutation-test.ss`
;;;
;;; Direct `gxtest` bridge linking Kontinuum's real `t/` test suite with the
;;; six Quint/LeanPoo code-bound empirical refutation subsystems declared in
;;; `t/conformance/refutation-suite.json` and `dev/proofs/lean/CodeBoundEmpiricalProtocols.lean`.
;;;
;;; Guards every concrete production defect caught during Red Phase live
;;; differential conformance:
;;;   1. `canonical-quotient-verifier.ss`: sibling-order invariance (`[root, 1, 0]`
;;;      vs `[root, 0, 1]`) — never retains duplicate `(parent, canonical-token)` siblings.
;;;   2. `tier-dram-bank.ss`: unallocated/freed HBM slab fail-closed commit —
;;;      pins `(bid, gen)` via `emmu-slab-retain-if-live-gen!` with zero slab leaks.
;;;   3. `tier-disk-store.ss`: in-place 4160-byte corruption self-healing on put —
;;;      never dedup-skips a corrupted `.kslab` file of identical length.
;;;   4. `epoch-continuation-ring.ss` & `spec-memo-index.ss`: atomic close-fence
;;;      barrier — once `closed-b` is flipped to 1, no mutation can slip through
;;;      before lock acquisition (`epoch-ring-fence-epoch!`, `smt-index-record!`).
;;;   5. `branch-steal-table.ss`: 44-bit epoch & 32-bit result overflow firewalls.
;;;   6. `turn-quiescent-config-governor.ss`: pinned-wave deferred hot-reload fence.

(import :std/test
        :std/os/pid
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/std/algorithms/still-ring-slab
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier
        :tao3k/kontinuum/runtime/emmu-kv/branch-steal-table
        :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank
        :tao3k/kontinuum/runtime/emmu-kv/tier-disk-store
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-scoring
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-state
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/runtime/emmu-kv/epoch-continuation-ring
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/runtime/emmu-kv/spec-memo-index
        :tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/stage)

(export code-bound-refutation-regression-test)

(def (%rm-rf! path)
  (when (with-catch (lambda (_) #f) (lambda () (and (file-info path #f) #t)))
    (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" path)))))
      (process-status p)
      (close-port p))))

(def code-bound-refutation-regression-test
  (test-suite "t/conformance: code-bound empirical refutation regressions"
    (test-case "canonical-quotient-verifier: [root, 1, 0] sibling-order dedup invariance"
      (let* ((qs  (make-equivalence-quotient-session 8 '((0 . 1) (2 . 3)) kl-limit-milli: 50))
             (t-a (s32vector 5 1 0))
             (p-a (s32vector -1 0 0))
             (t-b (s32vector 5 0 1))
             (p-b (s32vector -1 0 0)))
        (quotient-project-draft-tree! qs t-a p-a 3)
        (quotient-project-draft-tree! qs t-b p-b 3)
        (check (not (fx= (s32vector-ref t-a 1) (s32vector-ref t-a 2))) => #t)
        (check (not (fx= (s32vector-ref t-b 1) (s32vector-ref t-b 2))) => #t)
        (check (quotient-admit-token-match! qs 0 1) => #t)
        (check (quotient-admit-token-match! qs 1 1) => #f)))

    (test-case "tier-dram-bank: unallocated HBM slab offload commit fails closed with 0 leaks"
      (let* ((a         (emmu-arena-create 8 64))
             (live-bid  (emmu-slab-alloc! a))
             (probe-seq (emmu-seq-create a 2)))
        (unwind-protect
          (begin
            (emmu-slab-write-bytes! a live-bid (make-u8vector 64 #x77) 0 64)
            (s32vector-set! (emmu-seq-block-ids probe-seq) 0 live-bid)
            (s32vector-set! (emmu-seq-block-ids probe-seq) 1 5) ;; unallocated block -> read fault
            (set! (emmu-seq-num-blocks probe-seq) 2)
            (let ((probe-off (emmu-seq-offload-begin probe-seq)))
              (unwind-protect
                (begin
                  (emmu-seq-offload-copy-slice! probe-off probe-seq 0 1)
                  (check (emmu-seq-offload-commit! probe-off probe-seq) => 0)
                  (check (emmu-seq-released? probe-seq) => #f))
                (emmu-offload-seq-destroy! probe-off))))
          (begin
            (unless (emmu-seq-released? probe-seq)
              (emmu-seq-release-all! probe-seq))
            (emmu-arena-destroy! a)))))

    (test-case "tier-disk-store: in-place 4160-byte corruption self-heals on re-put"
      (let* ((dir   (string-append "/tmp/kont-t-conf-disk-" (number->string (getpid))))
             (bpb   4096)
             (arena (emmu-arena-create 8 bpb))
             (k     (make-u8vector 32 19))
             (khex  (hex-encode k))
             (path  (string-append dir "/" (substring khex 0 2) "/" khex ".kslab"))
             (pl    (make-u8vector bpb 73))
             (bid   (emmu-slab-alloc! arena))
             (_     (emmu-slab-write-bytes! arena bid pl 0 bpb))
             (bids  (make-s32vector 1 bid))
             (seq   (emmu-seq-assemble-from-blocks arena 1 bids 1)))
        (create-directory* dir)
        (let ((st (emmu-disk-store-create dir 8320 bpb 1 0 16)))
          (unwind-protect
            (begin
              (check (emmu-disk-store-put-block-keyed! st seq 0 k 0) => 1)
              ;; Corrupt on-disk file in-place preserving exact 4160-byte length.
              (call-with-output-file [path: path create: 'maybe truncate: #t]
                (lambda (p)
                  (let ((bad (make-u8vector 4160 99)))
                    (subu8vector-move! (string->bytes "KONTSLB1") 0 8 bad 0)
                    (u8vector-set! bad 28 1)
                    (write-subu8vector bad 0 4160 p)
                    (force-output p))))
              ;; Re-put MUST overwrite/self-heal (rc == 1, NOT dedup 0) and load byte-exact.
              (check (emmu-disk-store-put-block-keyed! st seq 0 k 0) => 1)
              (let ((lbid (emmu-disk-store-load-block-keyed! st arena k 0)))
                (check (fx>= lbid 0) => #t)
                (unwind-protect
                  (let ((rd (make-u8vector bpb 0)))
                    (emmu-slab-read-bytes! arena lbid rd 0 bpb)
                    (check (equal? rd pl) => #t))
                  (emmu-slab-release! arena lbid)))
              (check (emmu-disk-store-used-bytes st) => 4160)
              (check (emmu-disk-store-corrupt-rejects st) => 0))
            (begin
              (emmu-disk-store-destroy! st)
              (emmu-seq-release-all! seq)
              (emmu-arena-destroy! arena)
              (%rm-rf! dir))))))

    (test-case "branch-steal-table: 44-bit epoch & 32-bit result firewalls reject overflow"
      (let ((tbl (bs-table-create 4))
            (root32 (make-u8vector 32 0)))
        (unwind-protect
          (begin
            (let-values (((st1 _w1) (bs-slot-park! tbl 0 1 (+ +bs-max-epoch+ 1) 0 0 0 root32)))
              (check st1 => +bs-st-not-found+))
            (let-values (((st2 _w2) (bs-slot-park! tbl 0 1 -1 0 0 0 root32)))
              (check st2 => +bs-st-not-found+))
            (let-values (((st3 _w3) (bs-slot-accept-result! tbl 0 0 0 0 (+ #xFFFFFFFF 1) 0)))
              (check st3 => +bs-st-not-found+)))
          (bs-table-destroy! tbl))))

    (test-case "turn-quiescent-config-governor: pinned waves defer reload until quiescent"
      (let ((f (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+)))
        (check (turn-config-fence-open-turn! f) => #t)
        (turn-config-fence-apply-reload! f #f +TQCE-PROJ-DFA+ 8)
        (check (turn-config-fence-pending? f) => #t)
        (check (turn-config-fence-active-thinking? f) => #t)
        (check (turn-config-fence-close-think! f) => #t)
        (check (turn-config-fence-close-turn! f) => #t)
        (check (turn-config-fence-pending? f) => #f)
        (check (turn-config-fence-active-thinking? f) => #f)
        (check (turn-config-fence-safe? f) => #t)))

    (test-case "fabric-session: atomic close-fence blocks post-close mutations & exact epoch guard"
      (let* ((r  (epoch-ring-create 16))
             (cb (epoch-ring-closed-b r)))
        (atomic-fxbox-swap! cb 1 (memory-order acquire-release))
        (check (epoch-ring-destroyed? r) => #t)
        (check (epoch-ring-fence-epoch! r) => 0)
        (check (epoch-ring-enqueue! r 1 2 3) => 0)
        (check (epoch-ring-current-epoch r) => 0))
      (let ((idx  (smt-index-create 8 16))
            (toks (u32vector 1 2 3 4 5 6))
            (out6 (make-u64vector 6 0)))
        (atomic-fxbox-swap! (smt-direct-index-closed-b idx) 1 (memory-order acquire-release))
        (check (smt-index-closed-check? idx) => #t)
        (check (smt-direct-index-closed? idx) => #t)
        (check (smt-index-record! idx 1 0 0 1 toks 6) => 0)
        (check (smt-index-stats idx out6) => 0))
      (let ((na (emmu-arena-create-direct 4)))
        (check (emmu-direct-arena-closed? na) => #f)
        (atomic-fxbox-swap! (emmu-direct-arena-closed-b na) 1 (memory-order acquire-release))
        (check (emmu-direct-arena-closed? na) => #t)
        (check (emmu-pricing-sweep-direct! na 0 10 5 64 0.5 0.5) => 0)
        (check (emmu-verify-milestone-direct! na 0) => 0)
        (check (emmu-firewall-reset-direct! na) => 0)
        (check (emmu-vm-record-hit-direct! na 0 1) => 0))
      (let ((dir (string-append "/tmp/kont-epoch-reg-" (number->string (getpid)))))
        (%rm-rf! dir)
        (create-directory dir)
        (unwind-protect
          (let ((sym (string-append dir "/sym.bin"))
                (reg (string-append dir "/reg.bin")))
            (create-symbolic-link "/nonexistent/kontinuum-target" sym)
            (check (epoch-ledger-read sym) => -1)
            (check (epoch-ledger-persist! sym 5) => -1)
            (check (epoch-ledger-persist! reg 5.0) => -1))
          (%rm-rf! dir))))

    (test-case "pd-slab-stage: purge-vs-put race leaves zero closed ct zombies & clamps negative plen"
      (let* ((st-id   (string-append "gxtest-pd-slab-" (number->string (getpid))))
             (stream  42)
             (rel     0))
        (pd-slab-stage-bind-release-hook! st-id (lambda (_p) (set! rel (fx+ rel 1))))
        (unwind-protect
          (begin
            (check (pd-slab-stage-put-item! st-id "peer-a" stream 0 'slab-0 64 shm?: #t) => #t)
            (check (pd-slab-stage-purge-stage! st-id) => 1)
            (check rel => 1)
            ;; Fresh put on the exact purged key MUST succeed (no closed ct zombie)
            (check (pd-slab-stage-put-item! st-id "peer-b" stream 1 'slab-1 32 shm?: #t) => #t)
            (let-values (((sl cnt bts) (pd-slab-stage-take! st-id stream 1 timeout-s: 1.0)))
              (check (pair? sl) => #t)
              (check cnt => 1)
              (check bts => 32))
            ;; Negative plen MUST NOT underflow live-bytes
            (check (pd-slab-stage-put-item! st-id "peer-c" stream 2 'slab-neg -16 shm?: #t) => #t)
            (check (fx>= (cdr (assoc 'live-bytes (pd-slab-stage-stats))) 0) => #t)
            (check (pd-slab-stage-purge-stage! st-id) => 1))
          (begin
            (pd-slab-stage-purge-stage! st-id)
            (pd-slab-stage-bind-release-hook! st-id #f)))))

    (test-case "cluster-router-epp: injective owner-key, generation-tagged FIFO reinsert & bounded compaction"
      ;; 1. Cross-tenant delimiter-injection keys must never collide
      (check (string=? (cluster-router-owner-key "foo" "bar::baz")
                       (cluster-router-owner-key "foo::bar" "baz")) => #f)
      ;; 2. Stale tombstone from forget-owner! must never evict a newer re-inserted key
      (let ((r (make-cluster-router-epp
                 backends: '("http://127.0.0.1:19591" "http://127.0.0.1:19592")
                 admin-token: "epp-secret"
                 owner-capacity: 2)))
        (cluster-router-record-owner! r "t" "k1" 0)
        (cluster-router-record-owner! r "t" "k2" 1)
        (cluster-router-forget-owner! r "t" "k1")
        (cluster-router-record-owner! r "t" "k1" 0)
        (cluster-router-record-owner! r "t" "k3" 1)
        (check (cluster-router-lookup-owner r "t" "k1") => 0)
        (check (cluster-router-lookup-owner r "t" "k2") => #f)
        (check (cluster-router-lookup-owner r "t" "k3") => 1)
        ;; 3. Fail-closed constant-time admin check
        (check (cluster-router-admin-authorized? r "epp-secret") => #t)
        (check (cluster-router-admin-authorized? r "epp-secreT") => #f)
        (check (cluster-router-admin-authorized? r "") => #f))
      ;; 4. 400 record/forget churn cycles must stay strictly bounded (<= 2*cap)
      (let ((r (make-cluster-router-epp backends: '("http://127.0.0.1:19591") owner-capacity: 2)))
        (let lp ((i 0))
          (when (fx< i 400)
            (let ((k (string-append "r" (number->string i))))
              (cluster-router-record-owner! r "t" k 0)
              (cluster-router-forget-owner! r "t" k))
            (lp (fx+ i 1))))
        (let ((q (atomic-box-ref (.@ r owner-fifo-box))))
          (check (cluster-router-owner-count r) => 0)
          (check (fx<= (fx+ (length (car q)) (length (cdr q))) 4) => #t))))

    (test-case "interval-pruner: NaN/Inf keys/queries & negative sink/local fail closed"
      (let* ((slab  (interval-pruner-create 4 8))
             (ok-k  (make-f32vector 16 1.0))
             (nan-k (make-f32vector 16 1.0))
             (ok-q  (make-f32vector 8 1.0))
             (nan-q (make-f32vector 8 1.0))
             (kept  (make-u32vector 4 0))
             (stats (make-u32vector 5 0)))
        (f32vector-set! nan-k 9 +nan.0)
        (f32vector-set! nan-q 3 +nan.0)
        (check (interval-pruner-build-block! slab 0 ok-k 2 7 4) => 1)
        (check (interval-pruner-build-block! slab 1 ok-k 2 7 4) => 1)
        (check (interval-pruner-build-block! slab 2 ok-k 2 7 4) => 1)
        (check (interval-pruner-build-block! slab 3 ok-k 2 7 4) => 1)
        ;; NaN at token >= 1 MUST fail closed (never silently dropped)
        (check (interval-pruner-build-block! slab 1 nan-k 2 7 4) => 0)
        ;; Valid prune preserves sink & local blocks and exact bounds
        (check (interval-pruner-prune! slab ok-q 4 7 1 1 100.0 kept stats) => 1)
        (check (u32vector-ref stats 2) => 2)
        (check (u32vector-ref stats 3) => 2)
        ;; NaN query, NaN threshold, and negative sink/local MUST fail closed (0, never crash)
        (check (interval-pruner-prune! slab nan-q 4 7 1 1 0.0 kept stats) => 0)
        (check (interval-pruner-prune! slab ok-q 4 7 1 1 +nan.0 kept stats) => 0)
        (check (interval-pruner-prune! slab ok-q 4 7 -1 1 0.0 kept stats) => 0)
        (check (interval-pruner-prune! slab ok-q 4 7 1 -2 0.0 kept stats) => 0)))

    (test-case "think-risk-semiring: NaN/Inf LCB, negative Mahalanobis & non-negative semiring fail closed"
      (check (ascent-risk-oplus -10 5) => 0)
      (check (ascent-risk-otimes -50 10) => 10)
      (check (ascent-conformal-lcb-risk-milli +nan.0 0.05 100) => +ascent-risk-top32+)
      (check (ascent-conformal-lcb-risk-milli 0.9 +nan.0 100) => +ascent-risk-top32+)
      (check (ascent-conformal-lcb-risk-milli +inf.0 0.0 100) => +ascent-risk-top32+)
      (check (ascent-conformal-lcb-risk-milli 0.9 0.0 -5) => +ascent-risk-top32+)
      (check (ascent-conformal-lcb-risk-milli 0.9 0.0 999) => +ascent-risk-top32+)
      (let* ((p-live (ascent-pack-provenance-60 2 22 15))
             (p-ovf  (ascent-pack-provenance-60 2 22 (+ +ascent-risk-top32+ 99)))
             (rep    (ascent-evaluate-conformal-semiring
                       (list (list 'x 'a 'v p-live))
                       '() '((a b)) '((b z)) '((x b v))
                       lineage-epoch: 2 tau-cert-milli: 100
                       frontier-closed?: #f opaque-frame?: #f completeness-witness?: #t)))
        (check (ascent-provenance-risk-milli p-live) => 15)
        (check (ascent-provenance-risk-milli p-ovf) => +ascent-risk-top32+)
        (check (ascent-conformal-report-admitted? rep) => #f)
        (check (ascent-conformal-report-total-risk-milli rep) => +ascent-risk-top32+)))

    (test-case "still-ring-slab: bounded power-of-two capacity & enqueue/dequeue roundtrip"
      (let* ((ring (still-byte-ring-create 3 32))
             (msg  (string->bytes "kontinuum-slab"))
             (out  (make-u8vector 32 0)))
        (check (still-byte-ring-slot-count ring) => 4)
        (check (still-byte-ring-try-enqueue-slice! ring msg -1 4 7) => #f)
        (check (still-byte-ring-try-enqueue-slice! ring msg 2 4 7) => #t)
        (let-values (((ok0? n0 f0) (still-byte-ring-try-dequeue-slice! ring out 0)))
          (check ok0? => #t)
          (check n0 => 4)
          (check f0 => 7)
          (check (subu8vector out 0 n0) => (subu8vector msg 2 6)))
        (check (still-byte-ring-try-enqueue-slice! ring msg 0 (u8vector-length msg) 7) => #t)
        (check (still-byte-ring-depth ring) => 1)
        (let-values (((ok? n flags) (still-byte-ring-try-dequeue-slice! ring out 0)))
          (check ok? => #t)
          (check n => (u8vector-length msg))
          (check flags => 7)
          (check (subu8vector out 0 n) => msg))))))
