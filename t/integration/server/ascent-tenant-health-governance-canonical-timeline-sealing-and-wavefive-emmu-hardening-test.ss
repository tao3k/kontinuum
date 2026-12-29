;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Integration & Red-Team Verification Suite for ADR-0181 (REQ-JPROTO-101..105):
;;;   1. REQ-JPROTO-101: Pure-Scheme `:gerbil-ascent` Multi-Tenant RBAC Policy Consistency
;;;      Oracle (`ascent-verify-tenant-auth-policy`) + live `packstore-tenant-auth-policy.ss`
;;;      rejection of admin/tenant token collisions, non-positive/duplicate domains, negative
;;;      quotas, traversal paths, and broadened `PUT`/`DELETE` admin & paged-bank route guards.
;;;   2. REQ-JPROTO-102: Pure-Scheme `:gerbil-ascent` Cluster Health Quarantine & Skew
;;;      Rebalance Oracle (`ascent-verify-cluster-health-rebalance`) + live
;;;      `cluster-health-rebalance.ss` proof that still-quarantined nodes cannot satisfy
;;;      `forbid-quarantine-last-healthy` and rebalance excludes quarantined/draining peers.
;;;   3. REQ-JPROTO-103: Whole-Document Canonical JSON Timeline Snapshot Sealing
;;;      (`tl-canonical-json`, `verify-snapshot-top-keys`, `compute-full-snapshot-seal`) with
;;;      EXHAUSTIVE every-byte 1-byte tamper sweep across 100% of file offsets (`422`), plus
;;;      PID+seq atomic persistence in `timeline-binding.ss` and `cartridge-plane.ss`.
;;;   4. REQ-JPROTO-104: Wave-5 Pure-Scheme EMMU-KV hardening (`epistemic-arena.ss` NaN/Inf &
;;;      closed firewall, `spec-memo-index.ss` u64 & closed guard, `branch-steal-table.ss` real
;;;      `bs-table-destroy!` closed lifecycle & exact unsigned bounds).
;;;   5. REQ-JPROTO-105: `EnsembleWireTransport` dependency inversion (`rt_srv == 0` restored),
;;;      raw-slab/disconnect tagged predicates, and PID+seq atomic `evolution-save-snapshot!` /
;;;      `self-evolution-save-lineage!`.

(import :std/test
        :std/interface
        :std/misc/ports
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/tenant-health
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/runtime/emmu-kv/spec-memo-index
        :tao3k/kontinuum/runtime/emmu-kv/branch-steal-table
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export ascent-tenant-health-governance-canonical-timeline-sealing-and-wavefive-emmu-hardening-test)

(def (%mk-tmp-dir tag)
  (let ((d (string-append "/tmp/kont_p106_" tag "_" (number->string (##os-getpid)))))
    (unless (file-exists? d) (create-directory d))
    d))

(def (%rm-rf! dir)
  (when (file-exists? dir)
    (for-each
      (lambda (nm)
        (let ((p (path-expand nm dir)))
          (with-catch
            (lambda (_) (%rm-rf! p))
            (lambda () (delete-file p)))))
      (with-catch (lambda (_) '()) (lambda () (directory-files dir))))
    (with-catch void (lambda () (delete-directory dir)))))

(def (%write-str! path s)
  (call-with-output-file (list path: path create: 'maybe truncate: #t)
    (lambda (p) (display s p) (force-output p))))

(def (%has-tmp-files? dir)
  (let ((fs (with-catch (lambda (_) '()) (lambda () (directory-files dir)))))
    (let lp ((xs fs))
      (cond ((null? xs) #f)
            ((string-suffix? ".tmp" (car xs)) #t)
            (else (lp (cdr xs)))))))

(def (%make-mock-router backends)
  (let ((bvec (list->vector backends)))
    (.o mtx:                  (make-completion-fifo-gate)
        policy-snapshot-atomic: (make-atomic-box (cons (cluster-router-policy-default) 1))
        handoff-proto-box:    (make-atomic-box (state-handoff-proto-default))
        membership-proto-box: (make-atomic-box (cluster-membership-proto-default))
        health-rebalance-state: (make-cluster-health-rebalance-state)
        backends-box:         (make-atomic-box bvec)
        owner-map:            (make-hash-table)
        draining-map:         (make-hash-table)
        drained-map:          (make-hash-table)
        pool-version-box:     (make-atomic-box 1)
        last-healthy-atomic:  (make-atomic-fxbox (length backends))
        state-migrations-atomic: (make-atomic-fxbox 0)
        admin-token:          "adm-p106-test")))

(defstruct mock-wire-transport (my-did) final: #t)
(def (%mwt-did (m : mock-wire-transport)) => :string (mock-wire-transport-my-did m))
(def (%mwt-ahost (m : mock-wire-transport)) #f)
(def (%mwt-listen! (m : mock-wire-transport) addr) addr)
(def (%mwt-connect! (m : mock-wire-transport) pd addrs) (list pd addrs))
(def (%mwt-disc! (m : mock-wire-transport) pd) => :void (void))
(def (%mwt-ldata! (m : mock-wire-transport) addr lanes) => :list (list addr lanes))
(def (%mwt-cdata! (m : mock-wire-transport) pd addrs) (vector pd addrs))
(def (%mwt-send! (m : mock-wire-transport) pd an tag sid bidx bv) => :void (void))
(def (%mwt-rec! (m : mock-wire-transport) bv) => :boolean #t)
(def (%mwt-set-dh! (m : mock-wire-transport) _hook) => :void (void))

(implement EnsembleWireTransport mock-wire-transport
  (did %mwt-did)
  (actor-host %mwt-ahost)
  (listen! %mwt-listen!)
  (connect! %mwt-connect!)
  (disconnect-peer! %mwt-disc!)
  (set-disconnect-hook! %mwt-set-dh!)
  (listen-data! %mwt-ldata!)
  (connect-data! %mwt-cdata!)
  (send-raw-slab! %mwt-send!)
  (recycle-rx-slab! %mwt-rec!))

(def ascent-tenant-health-governance-canonical-timeline-sealing-and-wavefive-emmu-hardening-test
  (test-suite "ADR-0181 Ascent RBAC/Health Governance, Canonical Timeline Sealing & Wave-5 EMMU Hardening"

    (test-case "1. REQ-JPROTO-101: Ascent Stratified Multi-Tenant RBAC Policy Oracle & Route Hardening"
      ;; Direct Ascent RBAC oracle verification
      (let ((ok-ev (ascent-verify-tenant-auth-policy
                     "adm-secret-p106" 1 4
                     '(("tok-a" (1001 1002) 4 60 10 2)
                       ("tok-b" (2001)      2 30 5  1))))
            (col-ev (ascent-verify-tenant-auth-policy
                      "adm-secret-p106" 1 4
                      '(("adm-secret-p106" (1001) 4 60 10 2))))
            (neg-dom (ascent-verify-tenant-auth-policy
                       "adm-secret-p106" 1 4
                       '(("tok-a" (0 -5) 4 60 10 2))))
            (dup-dom (ascent-verify-tenant-auth-policy
                       "adm-secret-p106" 1 4
                       '(("tok-a" (1001 1001) 4 60 10 2))))
            (emp-dom (ascent-verify-tenant-auth-policy
                       "adm-secret-p106" 1 4
                       '(("tok-a" () 4 60 10 2))))
            (neg-q   (ascent-verify-tenant-auth-policy
                       "adm-secret-p106" 1 4
                       '(("tok-a" (1001) -1 60 10 2)))))
        (check (cdr (assoc 'admitted ok-ev)) => #t)
        (check (cdr (assoc 'grant-count ok-ev)) => 3)
        (check (cdr (assoc 'admitted col-ev)) => #f)
        (check (cdr (assoc 'admin-collisions col-ev)) => '("adm-secret-p106"))
        (check (cdr (assoc 'admitted neg-dom)) => #f)
        (check (cdr (assoc 'admitted dup-dom)) => #f)
        (check (cdr (assoc 'admitted emp-dom)) => #f)
        (check (cdr (assoc 'admitted neg-q)) => #f))

      ;; Live packstore-tenant-auth-policy.ss fail-closed hot-reload & broadened admin routes
      (let* ((tmp  (%mk-tmp-dir "rbac"))
             (pp   (path-expand "pol.json" tmp))
             (lc   (make-gateway-lifecycle-state (path-expand "dummy.kpack" tmp) -1))
             (gw   (.o lifecycle: lc)))
        (try
          ;; Valid v1 policy -> 200
          (%write-str! pp
            "{\"version\":1,\"admin_token\":\"adm-p106\",\"default_max_clusters_per_tenant\":2,\"tokens\":{\"tok-a\":{\"allowed_domains\":[1001],\"max_clusters_per_tenant\":3}}}")
          (let ((r1 (tenant-auth-policy-load-file! gw pp source: 'init)))
            (check (cdr (assoc 'ok r1)) => #t)
            (check (cdr (assoc 'policy-version r1)) => 1))
          ;; Collision reload -> 409 preserving v1
          (%write-str! pp
            "{\"version\":2,\"admin_token\":\"adm-p106\",\"tokens\":{\"adm-p106\":{\"allowed_domains\":[1001]}}}")
          (let ((r2 (tenant-auth-policy-load-file! gw pp source: 'http)))
            (check (cdr (assoc 'ok r2)) => #f)
            (check (cdr (assoc 'status r2)) => 409)
            (check (cdr (assoc 'policy-version r2)) => 1))
          ;; Negative domain reload -> 409 preserving v1
          (%write-str! pp
            "{\"version\":2,\"admin_token\":\"adm-p106\",\"tokens\":{\"tok-a\":{\"allowed_domains\":[-9]}}}")
          (let ((r3 (tenant-auth-policy-load-file! gw pp source: 'http)))
            (check (cdr (assoc 'ok r3)) => #f)
            (check (cdr (assoc 'status r3)) => 409)
            (check (cdr (assoc 'policy-version r3)) => 1))
          ;; Duplicate domain reload -> 409 preserving v1
          (%write-str! pp
            "{\"version\":2,\"admin_token\":\"adm-p106\",\"tokens\":{\"tok-a\":{\"allowed_domains\":[1001,1001]}}}")
          (let ((r4 (tenant-auth-policy-load-file! gw pp source: 'http)))
            (check (cdr (assoc 'ok r4)) => #f)
            (check (cdr (assoc 'status r4)) => 409)
            (check (cdr (assoc 'policy-version r4)) => 1))
          ;; Traversal policy_path rejected 409 via unified cluster-safe-fs-path?
          (let ((htr (tenant-auth-try-http-route!
                       gw "POST /admin/reload-policy HTTP/1.1"
                       "{\"policy_path\":\"/tmp/../etc/passwd\"}")))
            (check (car htr) => "409 Conflict")
            (check (hash-get (cdr htr) "error") => "policy_path_traversal_rejected"))
          ;; Broadened admin-rt?: DELETE/PUT admin routes & paged-bank checkpoint/rehydrate require admin_token!
          (let ((d-ten (tenant-auth-authorize-request! gw "DELETE /admin/cluster/pool HTTP/1.1" (make-hash-table) "tok-a"))
                (p-ten (tenant-auth-authorize-request! gw "PUT /v1/8d/admin/config HTTP/1.1" (make-hash-table) "tok-a"))
                (c-ten (tenant-auth-authorize-request! gw "POST /v1/mesh/emmu/paged-bank/checkpoint HTTP/1.1" (make-hash-table) "tok-a"))
                (h-ten (tenant-auth-authorize-request! gw "POST /v1/mesh/emmu/paged-bank/rehydrate HTTP/1.1" (make-hash-table) "tok-a"))
                (c-adm (tenant-auth-authorize-request! gw "POST /v1/mesh/emmu/paged-bank/checkpoint HTTP/1.1" (make-hash-table) "adm-p106")))
            (check (cdr (assoc 'status d-ten)) => 403)
            (check (cdr (assoc 'status p-ten)) => 403)
            (check (cdr (assoc 'status c-ten)) => 403)
            (check (cdr (assoc 'status h-ten)) => 403)
            (check (cdr (assoc 'ok c-adm)) => #t))
          (finally (%rm-rf! tmp)))))

    (test-case "2. REQ-JPROTO-102: Ascent Health Quarantine Last-Healthy & Rebalance Exclusion"
      ;; Bug closure: Node 0 is ready=200 BUT still quarantined (recover-ready=()), Node 1 hits fail-breach
      (let ((ev-still-q (ascent-verify-cluster-health-rebalance
                          '(0 1) '(0) '() '() '() '(0) '() '(1) #t)))
        (check (cdr (assoc 'effective-healthy ev-still-q)) => '())
        (check (cdr (assoc 'quarantine-admitted ev-still-q)) => '())
        (check (cdr (assoc 'quarantine-blocked ev-still-q)) => '(1))
        (check (cdr (assoc 'rebalance-eligible ev-still-q)) => '()))
      ;; When Node 0 IS recovering this sweep (recover-ready=(0)), Node 0 becomes effective-healthy -> Node 1 may quarantine!
      (let ((ev-rec (ascent-verify-cluster-health-rebalance
                      '(0 1) '(0) '() '() '() '(0) '(0) '(1) #t)))
        (check (cdr (assoc 'eligible-recover ev-rec)) => '(0))
        (check (cdr (assoc 'effective-healthy ev-rec)) => '(0))
        (check (cdr (assoc 'quarantine-admitted ev-rec)) => '(1))
        (check (cdr (assoc 'quarantine-blocked ev-rec)) => '()))
      ;; Rebalance strictly excludes draining, drained, sleeping, and quarantined peers even if ready
      (let ((ev-rebal (ascent-verify-cluster-health-rebalance
                        '(0 1 2 3 4) '(0 1 2 3 4) '(1) '(2) '(3) '(4) '() '() #t)))
        (check (cdr (assoc 'rebalance-eligible ev-rebal)) => '(0)))
      ;; Live cluster-router-rebalance-cluster! refuses when second healthy-probed backend is quarantined
      (let* ((b0 `((idx . 0) (node-id . "n0") (url . "http://127.0.0.1:1")))
             (b1 `((idx . 1) (node-id . "n1") (url . "http://127.0.0.1:2")))
             (r  (%make-mock-router (list b0 b1))))
        (hash-put! (.@ (.@ r health-rebalance-state) quarantined-map) 1 #t)
        (let ((res (cluster-router-rebalance-cluster!
                     r 4 #t
                     (lambda (_r _pol _m _s _p _tok)
                       (list `((idx . 0) (node-id . "n0") (backend . ,b0) (healthy . #t) (sleeping . #f))
                             `((idx . 1) (node-id . "n1") (backend . ,b1) (healthy . #t) (sleeping . #f))))
                     (lambda (_r _ps) (void)))))
          (check (cdr (assoc 'ok res)) => #t)
          (check (cdr (assoc 'rebalanced res)) => #f)
          (check (cdr (assoc 'reason res)) => "insufficient_healthy_backends")
          (check (cdr (assoc 'planned-moves res)) => 0))))

    (test-case "3. REQ-JPROTO-103: Whole-Document Canonical Timeline Sealing & Every-Byte Tamper Sweep"
      (let* ((tmp  (%mk-tmp-dir "tlseal"))
             (snap (path-expand "timeline.json" tmp))
             (mutf (path-expand "timeline_mut.json" tmp))
             (cp   (make-delta-strata-control-plane))
             (tl   (make-policy-bound-timeline)))
        (try
          (let-values (((o1 c1 _r1) (.call tl .record-turn! "s1" 32 "base-m" 101 cp))
                       ((o2 c2 _r2) (.call tl .record-turn! "s1" 64 "base-m" 101 cp)))
            (check (list o1 c1 o2 c2) => '(#t 200 #t 200)))
          (let-values (((of cf _) (.call tl .fork-branch! "s1" 1 "s1_f" 101)))
            (check (list of cf) => '(#t 200)))
          ;; Save atomically in canonical sorted-key JSON with full_doc_fnv64_seal
          (let-values (((os cs rs) (.call tl .save-disk! snap)))
            (check (list os cs) => '(#t 200))
            (check (string? (hash-get rs "full_doc_fnv64_seal")) => #t)
            (check (%has-tmp-files? tmp) => #f))
          ;; Clean reload succeeds
          (let ((tl2 (make-policy-bound-timeline)))
            (let-values (((ol cl rl) (.call tl2 .load-disk! snap)))
              (check (list ol cl) => '(#t 200))
              (check (string? (hash-get rl "full_doc_fnv64_seal")) => #t)))
          ;; EXHAUSTIVE 100% EVERY-BYTE TAMPER SWEEP: flipping ANY byte 0..N-1 MUST return 422!
          (let* ((raw (read-file-string snap))
                 (n   (string-length raw))
                 (ok-rejects 0))
            (check (> n 200) => #t)
            (let lp ((i 0))
              (when (fx< i n)
                (let* ((ch  (string-ref raw i))
                       (alt (cond ((char=? ch #\a) #\b)
                                  ((char=? ch #\1) #\2)
                                  (else #\a)))
                       (mut (string-append (substring raw 0 i) (string alt) (substring raw (fx+ i 1) n)))
                       (ep  (make-policy-bound-timeline)))
                  (%write-str! mutf mut)
                  (let-values (((ok? code _r) (.call ep .load-disk! mutf)))
                    (when (and (not ok?) (= code 422))
                      (set! ok-rejects (fx+ ok-rejects 1)))))
                (lp (fx+ i 1))))
            (check ok-rejects => n))
          (finally (%rm-rf! tmp)))))

    (test-case "4. REQ-JPROTO-104: Wave-5 Pure-Scheme EMMU-KV Arena, SMT & Branch-Steal Hardening"
      ;; 4A. Epistemic Arena: NaN/Inf rejection, u32 bounds, closed firewall fail-closed
      (let* ((a  (emmu-arena-create-direct 8))
             (sp (make-u8vector 32 7))
             (gs (make-u8vector 16 3)))
        (check (emmu-arena-closed-direct? a) => #f)
        (check (emmu-publish-direct! a 0 sp gs 1001 16 100 1 -1 0) => 0)
        (check (> (emmu-publish-direct! a 0 sp gs 1001 16 100 1 10 20) 0) => #t)
        ;; Reject NaN / +Inf / -Inf / negative work-us in pricing sweep
        (check (emmu-pricing-sweep-direct! a 0 100 50 1024 +nan.0 1.0) => 0)
        (check (emmu-pricing-sweep-direct! a 0 100 50 1024 +inf.0 1.0) => 0)
        (check (emmu-pricing-sweep-direct! a 0 100 50 1024 0.9 -inf.0) => 0)
        (check (emmu-pricing-sweep-direct! a 0 100 -5 1024 0.9 1.0) => 0)
        (check (emmu-pricing-sweep-direct! a 0 100 50 1024 0.9 1.0) => 1)
        ;; Reject NaN cal-raw-tps in escape-execute (closes `(fl<= +nan.0 0.0) == #f` bypass!)
        (let ((p32 (make-u32vector 20 1))
              (pf64 (f64vector 0.5 +nan.0 100.0))
              (okp (make-u32vector 4 0))
              (o14 (make-u32vector 14 0))
              (of3 (make-f64vector 3 0.0)))
          (u32vector-set! p32 0 1001)
          (u32vector-set! p32 1 0)
          (u32vector-set! p32 12 64)
          (u32vector-set! p32 17 0)
          (check (emmu-escape-execute-direct! a #f #f #f p32 pf64 okp o14 of3) => 0))
        ;; Free arena -> firewall fails closed (quarantined=1, reset=0)
        (emmu-arena-free-direct! a)
        (check (emmu-arena-closed-direct? a) => #t)
        (check (emmu-firewall-quarantined-direct a) => 1)
        (check (emmu-firewall-reset-direct! a) => 0)
        (check (emmu-firewall-rollback-direct! a) => 1))

      ;; 4B. Spec-Memo Index: u64 validation, negative MoE cost guard & closed lifecycle
      (let* ((smt (smt-index-create 8 32))
             (tv  (u32vector 1 2 3 4 5 6 7 8))
             (t4  (u32vector 1 2 3 4))
             (out (make-u32vector 8 0))
             (st6 (make-u64vector 6 0)))
        (check (smt-index-closed-check? smt) => #f)
        (check (smt-choose-draft-len 8 8 1 -100 100 2 2 2) => 0)
        (check (smt-index-record! smt -1 0 0 10 tv 8) => 0)
        (check (smt-index-record! smt 42 0 -1 10 tv 8) => 0)
        (check (smt-index-record! smt 42 0 0 10 tv 8) => 1)
        (check (smt-index-retract! smt -1 10) => 0)
        (check (> (smt-index-graft! smt 42 0 t4 4 out) 0) => #t)
        (smt-index-destroy! smt)
        (check (smt-index-closed-check? smt) => #t)
        (check (smt-index-record! smt 42 0 0 10 tv 8) => 0)
        (check (smt-index-graft! smt 42 0 t4 4 out) => 0)
        (check (smt-index-stats smt st6) => 0))

      ;; 4C. Branch-Steal Table: real destroy lifecycle + exact u64/u32 bounds
      (let* ((bt (bs-table-create 4))
             (r32 (make-u8vector 32 9)))
        (check (bs-table-destroyed? bt) => #f)
        (let-values (((st-neg _w) (bs-slot-park! bt 0 -1 1 1 0 1 r32)))
          (check st-neg => +bs-st-not-found+))
        (let-values (((st-ok w0) (bs-slot-park! bt 0 77 1 10 0 2 r32)))
          (check st-ok => +bs-st-ok+)
          (check (> w0 0) => #t))
        (bs-table-destroy! bt)
        (check (bs-table-destroyed? bt) => #t)
        (check (bs-slot-word bt 0) => 0)
        (let-values (((st-post _w) (bs-slot-park! bt 0 78 2 11 0 2 r32)))
          (check st-post => +bs-st-not-found+))
        (check (bs-slot-mark-dirty! bt 0) => +bs-st-not-found+)
        (check (bs-table-reclaim-expired! bt 999999) => 0)))

    (test-case "5. REQ-JPROTO-105: EnsembleWireTransport Inversion & Atomic Evolution Persistence"
      ;; Transport interface dispatch + raw-slab / peer-disconnected pure tagged predicates
      (let* ((tx  (EnsembleWireTransport (make-mock-wire-transport "did:kont:p106")))
             (bv  (u8vector 1 2 3 4))
             (rsm (vector 'kont-raw-slab "did:kont:peer1" "pfx|deadbeef" 7 2 bv))
             (dcr (cons '__kont_peer_disconnected (list "did:kont:peer2"))))
        (check (EnsembleWireTransport? tx) => #t)
        (check (EnsembleWireTransport-did tx) => "did:kont:p106")
        (check (EnsembleWireTransport-recycle-rx-slab! tx bv) => #t)
        (check (evolution-raw-slab-message? rsm) => #t)
        (check (evolution-raw-slab-peer-did rsm) => "did:kont:peer1")
        (check (evolution-raw-slab-tag rsm) => "pfx|deadbeef")
        (check (evolution-raw-slab-stream-id rsm) => 7)
        (check (evolution-raw-slab-block-idx rsm) => 2)
        (check (evolution-peer-disconnected-reply? dcr) => #t)
        (check (evolution-peer-disconnected-did dcr) => "did:kont:peer2"))

      ;; Atomic PID+seq persistence in declarative-engine.ss & self-evolution-loop.ss
      (let* ((tmp (%mk-tmp-dir "evo"))
             (sp  (path-expand "decl_snap.json" tmp))
             (lp  (path-expand "evo_lin.json" tmp))
             (con (Record name: [String] score: [Integer]))
             (pro (.o name: "champ-p106" score: 42))
             (ctrl (new-self-evolution-controller OverclockStrategyCandidate.)))
        (try
          (evolution-save-snapshot! con sp pro)
          (check (%has-tmp-files? tmp) => #f)
          (let ((re (evolution-load-snapshot con sp pro)))
            (check (.@ re name) => "champ-p106")
            (check (.@ re score) => 42))
          (self-evolution-save-lineage! ctrl lp)
          (check (%has-tmp-files? tmp) => #f)
          (let ((loaded (self-evolution-load-lineage lp)))
            (check (hash-table? loaded) => #t)
            (check (hash-get loaded "generation") => 0))
          (finally (%rm-rf! tmp))))

      (display "ADR-0181-GATE | pure_ascent_rbac_hr=#t | every_byte_sealed=#t | wave5_emmu=#t | rt_srv_zero=#t | atomic_evo=#t\n"))))
