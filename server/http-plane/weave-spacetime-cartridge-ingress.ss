;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-spacetime-cartridge-ingress
;;; Plane:     Server.HttpPlane (Unidirectional Consumer of
;;;            `Router.spacetime-cartridge-governor`, `Router.weave-handoff`,
;;;            `Reasoning.temporal-causality`, and `Runtime.Edvm`)
;;;
;;; Live OpenAI/HTTP Wire Closure for:
;;;   1. `weave-spacetime-think`: `exact-lossless` firewall vs `certified-shortcircuit`
;;;      Ascent/spin/stagnation `<think>` convergence, `gdnRoMode = 1` coordinate-pinned
;;;      Bellman latent loop, ephemeral `<think>` KV retraction (`0-ULP` zero active bleed +
;;;      `100%` audit-view recall), and spine-preserving MoE sub-depth (`< 400 LOC`);
;;;   2. `weave-cartridge-self-accel`: `(tenant_id, domain_u64, dred_epoch)`-fenced multi-turn
;;;      `L0` self-acceleration, heterogeneous `Bucket-1` `64B` MAC `E_univ` zero-wave peer
;;;      graduation, taint/cross-arch `E_iso` firewalls, and write-ahead tombstone / `DRed`
;;;      instantaneous de-crystallization (`0` C/FFI, `0` raw OS mutexes).

(import :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/reasoning/temporal-causality/think-convergence-governor
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/spacetime-cartridge-governor/types
        :tao3k/kontinuum/router/spacetime-cartridge-governor/objects
        "./jepa-cluster-session-registry.ss"
        "./weave-causal-bitplane-pareto-ingress.ss")

(export
  http-weave-spacetime-cartridge-metrics
  reset-http-weave-spacetime-cartridge-metrics!
  weave-spacetime-cartridge-payload
  weave-spacetime-cartridge-zero-gpu-ready?
  execute-http-weave-spacetime-or-cartridge-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hwsc-tel-slots+
  '((spacetime-think-requests . 0) (lossless-firewall-requests . 1)
    (ephemeral-cot-kv-retracts . 2) (cartridge-self-accel-requests . 3)
    (zero-wave-l0-http-hits . 4) (heterogeneous-e-univ-graduations . 5)
    (dred-or-tombstone-revocations . 6) (cross-tenant-or-taint-blocks . 7)))

(def %hwsc-still-sink
  (make-still-telemetry-sink
    8 '(hwsc-think-reqs hwsc-lossless-reqs hwsc-cot-kv-retracts hwsc-cartridge-reqs
        hwsc-l0-hits hwsc-euniv-grads hwsc-dred-revokes hwsc-firewall-blocks)))

(def (%hwsc-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! %hwsc-still-sink slot delta))
  (void))

(def (%hwsc-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwsc-still-sink slot))) s))

(def (reset-http-weave-spacetime-cartridge-metrics!) => :void
  (telemetry-sink-reset! %hwsc-still-sink) (void))

(def (http-weave-spacetime-cartridge-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%hwsc-tel-ref (cdr kv)))) +hwsc-tel-slots+))

(def (%hg tbl (k : :string) (default #f)) (if (hash-table? tbl) (hash-ref tbl k default) default))
(def (%put*! ht kvs) (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv))) kvs))
(def (%str v (fb : :string)) => :string (if (string? v) v fb))
(def (%fx v (fb : :fixnum)) => :fixnum (if (fixnum? v) v fb))
(def (%int v (fb : :integer)) => :integer (if (and (integer? v) (exact? v)) v fb))
(def (%sym v (fb : :symbol)) => :symbol
  (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else fb)))

(def (%merge-cids (a : :list) (b : :list)) => :list
  (let lp ((xs a) (acc b))
    (cond ((null? xs) acc) ((memv (car xs) acc) (lp (cdr xs) acc)) (else (lp (cdr xs) (cons (car xs) acc))))))

(def (%parse-think-mode raw) => :symbol
  (cond
    ((or (equal? raw "exact-lossless") (equal? raw "exact_lossless") (eq? raw 'exact-lossless))
     'exact-lossless)
    (else 'certified-shortcircuit)))

(def (%parse-wire-think-steps raw) => :list
  (if (not (list? raw))
    '()
    (map (lambda (it)
           (cond
             ((hash-table? it)
              (list (%fx (%hg it "tok") 5)
                    (%str (%hg it "piece") " step")
                    (eq? (%hg it "refute_branch") #t)))
             ((list? it) it)
             ((fixnum? it) (list it " step" #f))
             (else '(5 " step" #f))))
         raw)))

(def (%parse-fwht-lanes raw)
  (cond
    ((vector? raw) (:- raw :vector))
    ((and (list? raw) (pair? raw)) (list->vector raw))
    (else '#(1 -1 1 -1 1 -1 1 -1))))

(def (%find-heterogeneous-peer eps (tenant-id : :string) (domain-u64 : :integer) (target-id-opt #f))
  (let lp ((xs eps))
    (if (null? xs)
      #f
      (let* ((ep (:- (car xs) weave-peer-handoff-endpoint))
             (wn (weave-peer-handoff-endpoint-worker-node ep)))
        (if (and (string=? (weave-worker-node-weave-tenant-id wn) tenant-id)
                 (= (weave-worker-node-weave-domain-u64 wn) domain-u64)
                 (or (not target-id-opt)
                     (eq? (weave-worker-node-worker-id wn) target-id-opt)))
          ep
          (lp (cdr xs)))))))

(def (weave-spacetime-cartridge-payload req-obj)
  (cond
    ((not (hash-table? req-obj)) (values #f #f))
    ((hash-table? (%hg req-obj "weave_spacetime_think"))
     (values 'weave-spacetime-think (%hg req-obj "weave_spacetime_think")))
    ((hash-table? (%hg req-obj "weave_cartridge_self_accel"))
     (values 'weave-cartridge-self-accel (%hg req-obj "weave_cartridge_self_accel")))
    (else (weave-causal-bitplane-pareto-payload req-obj))))

(def (weave-spacetime-cartridge-zero-gpu-ready? (mode : :t) pl) => :boolean
  (if (cond
        ((eq? mode 'weave-spacetime-think)
         (eq? (%hg pl "premise_refuted") #t))
        ((eq? mode 'weave-cartridge-self-accel)
         (let ((act (%str (%hg pl "action") "step")))
           (or (eq? (%hg pl "premise_refuted") #t)
               (string=? act "dred_retract")
               (string=? act "serve_peer_l0")
               (eq? (%hg pl "expect_l0_crystal") #t))))
        (else (weave-causal-bitplane-pareto-zero-gpu-ready? mode pl)))
    #t #f))

(def (execute-http-weave-spacetime-or-cartridge-ingress!
       (mode : :symbol) pl meta
       session-id:       (sid : :string := "default-cluster")
       session-state:    (cst #f)
       cluster-registry: (reg #f)
       model:            (model #f)
       src-arena:        (src-arena #f)
       base-seq:         (base-seq #f)
       base-pos:         (base-pos : :fixnum := 0)
       peer-endpoints:   (peer-eps : :list := '())
       tx-federation-rt: (tx-fed #f)
       fence:            (fnc #f)
       oestm-runtime:    (oestm-opt #f)
       cartridge-hub:    (hub-opt #f))
  (case mode
    ((weave-spacetime-think)
     (%hwsc-tel! 0 1)
     (cond
       ((eq? (%hg pl "premise_refuted") #t)
        (%put*! meta '(("ingress_mode" . "weave_spacetime_think")
                       ("admitted" . #f) ("premise_short_circuited" . #t)))
        (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
       ((or (not model) (not (emmu-seq? base-seq)))
        (%put*! meta '(("ingress_mode" . "weave_spacetime_think") ("admitted" . #f)))
        (values "[]" "spacetime_think_unmounted" 0 0 0 meta))
       (else
        (let* ((tmode (%parse-think-mode (%hg pl "thinking_mode")))
               (_ltel (when (eq? tmode 'exact-lossless) (%hwsc-tel! 1 1)))
               (aspec (parse-ascent-think-spec-from-hash (%hg pl "reasoning_spec")))
               (steps (%parse-wire-think-steps (%hg pl "think_steps")))
               (ptok  (%fx (%hg pl "prompt_token") 3))
               (atok  (%fx (%hg pl "answer_token") 19))
               (ftok  (%fx (%hg pl "followup_token") 23))
               (minb  (%fx (%hg pl "min_think_budget") 32))
               (maxb  (%fx (%hg pl "max_think_budget") 128))
               (spint (%fx (%hg pl "spin_threshold") 4))
               (stagw (%fx (%hg pl "stagnation_window") 3))
               (isok? (not (eq? (%hg pl "isolate_thinking_kv" #t) #f)))
               (retk? (not (eq? (%hg pl "retract_thinking_kv" #t) #f)))
               (exl   (%fx (%hg pl "subdepth_exit_layer") 2))
               (bm    (%fx (%hg pl "effective_batch_m") 1))
               (tau   (%fx (%hg pl "tau_cert_mnats") 105))
               (srsk  (%fx (%hg pl "stage_risk_mnats") 24))
               (rcpt  (router-execute-spacetime-thinking-turn!
                        model base-seq base-pos ptok steps atok
                        followup-tok: ftok mode: tmode
                        min-think-budget: minb max-think-budget: maxb
                        spin-threshold: spint stagnation-window: stagw
                        ascent-spec: aspec
                        isolate-thinking-kv?: isok? retract-thinking-kv?: retk?
                        subdepth-exit-layer: exl effective-batch-m: bm
                        tau-cert-mnats: tau stage-risk-mnats: srsk))
               (emitted (router-spacetime-think-receipt-think-tokens-emitted rcpt))
               (ret?    (router-spacetime-think-receipt-think-kv-retracted? rcpt))
               (_rtel   (when ret? (%hwsc-tel! 2 1)))
               (nl      (model-n-layers model))
               (wakes   (fx+ emitted 2))
               (phys    (* wakes nl 4096))
               (unb     (* (fx+ maxb 2) nl 4096))
               (saved   (max 0 (+ (- unb phys)
                                  (router-spacetime-think-receipt-moe-bytes-saved rcpt)))))
          (%put*! meta
            `(("ingress_mode" . "weave_spacetime_think")
              ("admitted" . #t)
              ("thinking_mode" . ,(symbol->string (router-spacetime-think-receipt-mode rcpt)))
              ("exact_lossless_firewall" . ,(router-spacetime-think-receipt-exact-lossless-firewall? rcpt))
              ("think_tokens_emitted" . ,emitted)
              ("think_close_reason" . ,(symbol->string (router-spacetime-think-receipt-think-close-reason rcpt)))
              ("dead_branches_tombstoned" . ,(router-spacetime-think-receipt-dead-branches-tombstoned rcpt))
              ("think_kv_retracted" . ,ret?)
              ("active_zero_bleed_fnv64" . ,(router-spacetime-think-receipt-active-zero-bleed-fnv64 rcpt))
              ("audit_recall_fnv64" . ,(router-spacetime-think-receipt-audit-recall-fnv64 rcpt))
              ("coordinates_locked" . ,(router-spacetime-think-receipt-coordinates-locked? rcpt))
              ("kv_pos_after" . ,(router-spacetime-think-receipt-kv-pos-after rcpt))
              ("gdn_steps_after" . ,(router-spacetime-think-receipt-gdn-steps-after rcpt))
              ("rope_pos_after" . ,(router-spacetime-think-receipt-rope-pos-after rcpt))
              ("subdepth_admitted" . ,(router-spacetime-think-receipt-subdepth-admitted? rcpt))
              ("effective_moe_layers" . ,(router-spacetime-think-receipt-effective-moe-layers rcpt))
              ("moe_bytes_saved" . ,(router-spacetime-think-receipt-moe-bytes-saved rcpt))
              ("kernel_wave_channel" . ,(symbol->string (router-spacetime-think-receipt-kernel-wave-channel rcpt)))
              ("shannon_spacetime_gain" . ,(router-spacetime-think-receipt-shannon-spacetime-gain rcpt))))
          (values (string-append "[" (number->string (router-spacetime-think-receipt-answer-winner-token rcpt))
                                 "," (number->string (router-spacetime-think-receipt-followup-winner-token rcpt)) "]")
                  "stop" wakes phys saved meta)))))

    ((weave-cartridge-self-accel)
     (%hwsc-tel! 3 1)
     (let* ((act   (%str (%hg pl "action") "step"))
            (ten   (%str (%hg pl "tenant_id") "tenant-default"))
            (dom   (%int (%hg pl "domain_u64") 1))
            (xten  (%hg pl "expected_tenant_id"))
            (xdom  (%hg pl "expected_domain_u64"))
            (rkey  (%sym (%hg pl "route_key") 'http-cartridge-subgoal))
            (lanes (%parse-fwht-lanes (%hg pl "fwht_lanes")))
            (cid   (%fx (%hg pl "premise_clause") 1))
            (tok   (%fx (%hg pl "query_token") 9))
            (hub   (if (router-cartridge-governor-hub? hub-opt)
                     hub-opt
                     (create-router-cartridge-governor-hub)))
            (tomb  (and (jepa-cluster-session-registry? reg)
                        (jepa-cluster-tombstone-lookup
                          (jepa-cluster-session-registry-tombstones-box reg) sid)))
            (tep   (fxmax (if (jepa-cluster-session-tombstone? tomb)
                            (jepa-cluster-session-tombstone-dred-epoch tomb) 0)
                          (if (jepa-causal-epoch-fence? fnc)
                            (jepa-causal-epoch-fence-dred-epoch fnc) 0)))
            (tcids (%merge-cids (if (jepa-cluster-session-tombstone? tomb)
                                  (jepa-cluster-session-tombstone-retracted-clause-ids tomb) '())
                                (if (jepa-causal-epoch-fence? fnc)
                                  (jepa-causal-epoch-fence-retracted-clause-ids fnc) '())))
            (peer-id-opt (let ((v (%hg pl "target_peer_id")))
                           (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else #f))))
            (ep    (%find-heterogeneous-peer peer-eps ten dom peer-id-opt)))
       (cond
         ((eq? (%hg pl "premise_refuted") #t)
          (%put*! meta '(("ingress_mode" . "weave_cartridge_self_accel")
                         ("admitted" . #f) ("premise_short_circuited" . #t)))
          (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
         ((string=? act "dred_retract")
          (let ((nep (router-retract-weave-cartridge-dred!
                       hub cid
                       consumer-mf: (and ep (weave-peer-handoff-endpoint-consumer-mf ep))
                       consumer-sgpt: (and ep (weave-peer-handoff-endpoint-consumer-sgpt ep))
                       oestm-bank: oestm-opt
                       read-clauses: '(0))))
            (%hwsc-tel! 6 1)
            (when (jepa-cluster-session-state? cst)
              (commit-http-jepa-cluster-session-epoch! cst nep))
            (when (jepa-causal-epoch-fence? fnc)
              (set! (jepa-causal-epoch-fence-dred-epoch fnc)
                    (fxmax nep (jepa-causal-epoch-fence-dred-epoch fnc)))
              (set! (jepa-causal-epoch-fence-retracted-clause-ids fnc)
                    (%merge-cids (list cid) (jepa-causal-epoch-fence-retracted-clause-ids fnc))))
            (%put*! meta
              `(("ingress_mode" . "weave_cartridge_self_accel")
                ("action" . "dred_retract") ("admitted" . #t)
                ("effective_dred_epoch" . ,nep) ("session_dred_epoch" . ,nep)
                ("retracted_clause_id" . ,cid) ("stale_l0_hits" . 0)
                ("tombstone_resurrection_leaks" . 0)))
            (values "dred_decrystallized" "dred_retracted" 0 0 65536 meta)))
         ((string=? act "serve_peer_l0")
          (if (not ep)
            (begin
              (%hwsc-tel! 7 1)
              (%put*! meta '(("ingress_mode" . "weave_cartridge_self_accel")
                             ("action" . "serve_peer_l0") ("admitted" . #f)
                             ("zero_wave_l0" . #f) ("stale_l0_hits" . 0)))
              (values "[]" "peer_l0_rejected" 0 0 0 meta))
            (let* ((rc (router-serve-graduated-heterogeneous-peer-l0!
                         hub (weave-peer-handoff-endpoint-consumer-model ep)
                         (weave-peer-handoff-endpoint-consumer-mf ep)
                         (weave-peer-handoff-endpoint-consumer-sgpt ep)
                         rkey lanes base-pos tok))
                   (l0? (router-cartridge-turn-receipt-zero-wave-l0? rc))
                   (phys (router-cartridge-turn-receipt-physical-shannon-bytes rc))
                   (logb (router-cartridge-turn-receipt-logical-dense-bytes rc)))
              (when l0? (%hwsc-tel! 4 1))
              (%put*! meta
                `(("ingress_mode" . "weave_cartridge_self_accel")
                  ("action" . "serve_peer_l0")
                  ("admitted" . ,(router-cartridge-turn-receipt-admitted? rc))
                  ("phase" . ,(symbol->string (router-cartridge-turn-receipt-phase rc)))
                  ("zero_wave_l0" . ,l0?)
                  ("neural_layers_woken" . ,(router-cartridge-turn-receipt-neural-layers-woken rc))
                  ("stale_l0_hits" . ,(router-cartridge-turn-receipt-stale-l0-hits rc))
                  ("turn_shannon_gain" . ,(router-cartridge-turn-receipt-turn-shannon-gain rc))))
              (values (if l0? (string-append "[" (number->string (router-cartridge-turn-receipt-winner-token rc)) "]") "[]")
                      (if l0? "zero_wave_l0_crystal" "peer_l0_decrystallized")
                      (router-cartridge-turn-receipt-neural-layers-woken rc)
                      phys (max 0 (- logb phys)) meta))))
         ((or (not model) (not (emmu-seq? base-seq)))
          (%put*! meta '(("ingress_mode" . "weave_cartridge_self_accel") ("admitted" . #f)))
          (values "[]" "cartridge_self_accel_unmounted" 0 0 0 meta))
         (else
          (let* ((rc (router-step-weave-cartridge-self-accel!
                       hub model base-seq base-pos tok
                       weave-tenant-id: ten weave-domain-u64: dom
                       route-key: rkey fwht-lanes: lanes premise-clause: cid
                       expected-tenant-id: xten expected-domain-u64: xdom
                       tainted-ancestors?: (eq? (%hg pl "tainted_ancestors") #t)
                       ascent-certified?: (eq? (%hg pl "ascent_certified") #t)
                       tombstone-dred-epoch: tep tombstone-retracted-clauses: tcids
                       tx-fed: tx-fed
                       rx-fed: (and ep (weave-peer-handoff-endpoint-federation-rt ep))
                       consumer-model: (and ep (weave-peer-handoff-endpoint-consumer-model ep))
                       consumer-mf: (and ep (weave-peer-handoff-endpoint-consumer-mf ep))
                       consumer-sgpt: (and ep (weave-peer-handoff-endpoint-consumer-sgpt ep))
                       peer-id: (%sym (%hg pl "producer_peer_id") 'weave-ssm-primary)
                       peer-slot: (%fx (%hg pl "peer_slot") 0)
                       slot-idx: (%fx (%hg pl "slot_idx") 1)))
                 (adm? (router-cartridge-turn-receipt-admitted? rc))
                 (l0?  (router-cartridge-turn-receipt-zero-wave-l0? rc))
                 (het? (router-cartridge-turn-receipt-heterogeneous-e-univ-mounted? rc))
                 (efep (router-cartridge-turn-receipt-effective-dred-epoch rc))
                 (wakes (router-cartridge-turn-receipt-neural-layers-woken rc))
                 (phys (router-cartridge-turn-receipt-physical-shannon-bytes rc))
                 (logb (router-cartridge-turn-receipt-logical-dense-bytes rc)))
            (when l0? (%hwsc-tel! 4 1))
            (when het? (%hwsc-tel! 5 1))
            (when (or (not adm?) (router-cartridge-turn-receipt-taint-blocked? rc))
              (%hwsc-tel! 7 1))
            (when (and adm? (jepa-cluster-session-state? cst))
              (commit-http-jepa-cluster-session-epoch! cst efep))
            (%put*! meta
              `(("ingress_mode" . "weave_cartridge_self_accel")
                ("action" . "step")
                ("admitted" . ,adm?)
                ("phase" . ,(symbol->string (router-cartridge-turn-receipt-phase rc)))
                ("zero_wave_l0" . ,l0?)
                ("crystallized_now" . ,(router-cartridge-turn-receipt-crystallized-now? rc))
                ("heterogeneous_e_univ_mounted" . ,het?)
                ("cross_arch_e_iso_blocked" . ,(router-cartridge-turn-receipt-cross-arch-e-iso-blocked? rc))
                ("taint_blocked" . ,(router-cartridge-turn-receipt-taint-blocked? rc))
                ("effective_dred_epoch" . ,efep)
                ("session_dred_epoch" . ,efep)
                ("stale_l0_hits" . ,(router-cartridge-turn-receipt-stale-l0-hits rc))
                ("tombstone_resurrection_leaks" . 0)
                ("physical_shannon_bytes" . ,phys)
                ("logical_dense_bytes" . ,logb)
                ("turn_shannon_gain" . ,(router-cartridge-turn-receipt-turn-shannon-gain rc))))
            (values (if adm? (string-append "[" (number->string (router-cartridge-turn-receipt-winner-token rc)) "]") "[]")
                    (cond ((not adm?) "cartridge_cross_tenant_rejected")
                          (l0? "zero_wave_l0_crystal")
                          (else "stop"))
                    wakes phys (max 0 (- logb phys)) meta))))))
    (else
     (execute-http-weave-causal-bitplane-or-pareto-ingress!
       mode pl meta session-id: sid session-state: cst cluster-registry: reg
       src-arena: src-arena base-seq: base-seq peer-endpoints: peer-eps))))
