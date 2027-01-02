;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/prefix-directory.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/prefix-directory)

(include "conformance-funflow-runner.ss")

(defstruct %mock-wire-tx (did-str) transparent: #t)
(defmethod {did %mock-wire-tx} (lambda (self) (%mock-wire-tx-did-str self)))
(defmethod {actor-host %mock-wire-tx} (lambda (_self) #f))
(defmethod {listen! %mock-wire-tx} (lambda (_self _addr) #f))
(defmethod {connect! %mock-wire-tx} (lambda (_self _pdid _addrs) #f))
(defmethod {disconnect-peer! %mock-wire-tx} (lambda (_self _pdid) (void)))
(defmethod {set-disconnect-hook! %mock-wire-tx} (lambda (_self _hook) (void)))
(defmethod {listen-data! %mock-wire-tx} (lambda (_self _addr _lanes) '()))
(defmethod {connect-data! %mock-wire-tx} (lambda (_self _pdid _addrs) #f))
(defmethod {send-raw-slab! %mock-wire-tx} (lambda (_self _p _a _t _s _b _u) (void)))
(defmethod {recycle-rx-slab! %mock-wire-tx} (lambda (_self _buf) #t))

(def (%mk-live-prefix-dir)
  (let* ((host (make-%mock-wire-tx "did:kont:node-local"))
         (reg  (make-lineage-registry "w66-pdir-reg" PrefixDirectoryPolicySpec
                 (list (cons "default" EvolvablePrefixDirectoryPolicy.))
                 manifest-path: "/tmp/w66-pdir-reg.json"))
         (ov   (make-ensemble-overlay reg node-id: "did:kont:node-local" subcluster-id: "sub-alpha"))
         (led  (make-peer-score-ledger local-peer-id: "did:kont:node-local"))
         (wn   (make-ensemble-wire-node host ov led (lambda (_c) (.o score_milli: 2000))))
         (dir  (make-prefix-directory host #f wn ov led local-subcluster: "sub-alpha")))
    (values dir led ov)))

(def %p8-shared-dir
  (let-values (((dir _led _ov) (%mk-live-prefix-dir)))
    (prefix-directory-register-peer! dir "did:kont:peer-1" "sub-alpha" load: 10 max-batch-cap: 100 rtt-ms: 2)
    (prefix-directory-advertise! dir "pfx:shared" "sha256:abc" "tenant-a" "did:kont:peer-1" "sub-alpha" timestamp-ms: 1000)
    dir))

(.def (ReasoningEvolutionPrefixDirectorySafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-prefix-directory-safety"
  source-path:          "reasoning/evolution/prefix-directory.ss"
  boundary-probe-id:    "reasoning-evolution-prefix-directory-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-prefix-directory-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed Domain 11 POO prototypes & policy evolution
    (cf-assert-true! "sealed"  (prefix-directory-sealed?))
    (cf-assert-true! "pol-obj" (object? PrefixDirectoryPolicy.))
    (cf-assert-true! "evo-obj" (object? EvolvablePrefixDirectoryPolicy.))
    (let-values (((dsum dchamp trials)
                  (evolution-evolve-prefix-directory-policy!
                    snapshot-path: "/tmp/w66-prefix-dir-evo.json"
                    lookup-hits: 5 stale-evicts: 2 slabs-staged: 3 bytes-saved: 4096)))
      (cf-assert-true! "evo-sum"   (object? dsum))
      (cf-assert-true! "evo-ch"    (object? dchamp))
      (cf-assert-true! "evo-tr"    (pair? trials))
      (cf-assert-true! "evo-spd"   (> (.@ dsum champion_speedup_milli) 1600)))

    ;; 2. Live directory: peer register, load update, advertise, quarantine/unbridged/invalid drops
    (let-values (((dir led _ov) (%mk-live-prefix-dir)))
      (cf-assert-true! "dir?" (prefix-directory? dir))
      (prefix-directory-register-peer! dir "did:kont:dec-1" "sub-alpha" load: 20 max-batch-cap: 100 rtt-ms: 4)
      (prefix-directory-register-peer! dir "did:kont:dec-2" "sub-alpha" load: 5  max-batch-cap: 100 rtt-ms: 1)
      (prefix-directory-update-peer-load! dir "did:kont:dec-1" 30 warm-keys: '("pfx:warm-a"))

      ;; Empty field rejected fail-closed
      (let-values (((ok? rsn) (prefix-directory-advertise! dir "" "sha256:x" "t1" "did:kont:dec-1" "sub-alpha")))
        (cf-assert-false! "adv-emp" ok?)
        (cf-assert-true!  "adv-emp-r" (string=? rsn "invalid-prefix-advertisement-fields")))

      ;; Quarantined peer advertisement rejected (bumps quarantine-drops)
      (gossip-ledger-apply-penalty! led "did:kont:evil" "sub-alpha" 60)
      (let-values (((ok? rsn) (prefix-directory-advertise! dir "pfx:q" "sha256:q" "t1" "did:kont:evil" "sub-alpha")))
        (cf-assert-false! "adv-quar" ok?)
        (cf-assert-true!  "adv-quar-r" (string=? rsn "advertiser-quarantined-or-revoked"))
        (cf-assert-eq!    "qdrop-1" (prefix-directory-quarantine-drops dir) 1))

      ;; Unbridged remote subcluster rejected
      (let-values (((ok? rsn) (prefix-directory-advertise! dir "pfx:rem" "sha256:r" "t1" "did:kont:dec-1" "sub-remote")))
        (cf-assert-false! "adv-unbr" ok?)
        (cf-assert-true!  "adv-unbr-r" (string=? rsn "unbridged-subcluster-advertisement")))

      ;; Valid local advertisement + zero-alloc lookup + hotspot detection
      (let-values (((ok1 r1) (prefix-directory-advertise! dir "pfx:k1" "sha256:1" "tenant-a" "did:kont:dec-1" "sub-alpha" timestamp-ms: 1000))
                   ((ok2 r2) (prefix-directory-advertise! dir "pfx:k1" "sha256:1" "tenant-a" "did:kont:dec-2" "sub-alpha" timestamp-ms: 1000)))
        (cf-assert-true! "adv1-ok" ok1) (cf-assert-true! "adv1-r" (string=? r1 "advertised-local"))
        (cf-assert-true! "adv2-ok" ok2) (cf-assert-true! "adv2-r" (string=? r2 "advertised-local")))
      (cf-assert-eq! "ent-len" (length (prefix-directory-entries dir "pfx:k1" now-ms: 1000)) 2)

      ;; Cross-tenant lookup strictly blocked (bumps cross-tenant-drops)
      (let ((xt (prefix-directory-lookup! dir "pfx:k1" "tenant-b" now-ms: 1200)))
        (cf-assert-false! "xt-found" (.@ xt found))
        (cf-assert-true!  "xt-rsn"   (string=? (.@ xt reason) "cross-tenant-prefix-forbidden"))
        (cf-assert-eq!    "xtdrop-1" (prefix-directory-cross-tenant-drops dir) 1))

      ;; Same-tenant lookup succeeds & increments lookup-hits + triggers hotspot at threshold=4
      (let ((l1 (prefix-directory-lookup! dir "pfx:k1" "tenant-a" now-ms: 1200)))
        (cf-assert-true!  "l1-ok"  (.@ l1 found))
        (cf-assert-false! "l1-hot" (.@ l1 hotspot_detected))
        (cf-assert-eq!    "hits-1" (prefix-directory-lookup-hits dir) 1))
      (prefix-directory-lookup! dir "pfx:k1" "tenant-a" now-ms: 1200)
      (prefix-directory-lookup! dir "pfx:k1" "tenant-a" now-ms: 1200)
      (let ((l4 (prefix-directory-lookup! dir "pfx:k1" "tenant-a" now-ms: 1200)))
        (cf-assert-true! "l4-ok"  (.@ l4 found))
        (cf-assert-true! "l4-hot" (.@ l4 hotspot_detected)))

      ;; Stale lookup misses & bounded stale eviction reclaims entries
      (let ((ls (prefix-directory-lookup! dir "pfx:k1" "tenant-a" now-ms: 9000)))
        (cf-assert-false! "ls-miss" (.@ ls found))
        (cf-assert-true!  "ls-rsn"  (string=? (.@ ls reason) "prefix-entries-stale")))
      (let ((ev (prefix-directory-evict-stale! dir 9000)))
        (cf-assert-eq! "ev-2"   ev 2)
        (cf-assert-eq! "ev-tot" (prefix-directory-stale-evictions dir) 2)
        (cf-assert-eq! "ent-0"  (length (prefix-directory-entries dir "pfx:k1" now-ms: 9000)) 0))))

  worker-step!:
  (lambda (_ctx _wid _iter)
    (cf-assert-true! "p8-sealed" (prefix-directory-sealed?))
    (let ((r (prefix-directory-lookup! %p8-shared-dir "pfx:shared" "tenant-a" now-ms: 1500)))
      (cf-assert-true! "p8-hit" (.@ r found)))
    (let ((x (prefix-directory-lookup! %p8-shared-dir "pfx:shared" "tenant-evil" now-ms: 1500)))
      (cf-assert-false! "p8-xt" (.@ x found))))

  check-state!:
  (lambda (st tag)
    (let ((fl    (cf-state-int  st "fanoutLimit"))
          (lh    (cf-state-int  st "lookupHits"))
          (qd    (cf-state-int  st "quarantineDrops"))
          (xd    (cf-state-int  st "crossTenantDrops"))
          (bad?  (cf-state-bool st "tenantOrSovereignLeakObserved"))
          (seal? (cf-state-bool st "directorySealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-true!  (string-append tag ":fl") (and (fx>= fl 1) (fx<= fl 8)))
      (cf-assert-true!  (string-append tag ":cnts") (and (fx>= lh 0) (fx>= qd 0) (fx>= xd 0)))
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (prefix-directory-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionPrefixDirectorySafetySpec. args))
