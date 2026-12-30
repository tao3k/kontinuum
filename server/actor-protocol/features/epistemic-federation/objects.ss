;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(actor-protocol +epistemic-federation)`:
;;;   1. `Bucket-3` (`2 x 8 MiB` Ping-Pong) Split-Merkle Live GPU `Σ_c^(4)` Publisher,
;;;      Tail-Token/Tombstone Journal & Torn-Slot-Resilient `SIGKILL` Takeover.
;;;   2. `Bucket-1` (`64 KiB`) Dual-Process Two-Sort Lemma Cartridge Transport over
;;;      `32 MiB` `MAP_SHARED` Staging Ring (`kont_ic_post_tx` / `kont_ic_harvest_cq`)
;;;      with `EpistemicEnvelopeContractMixin.` + Live GPU `Tier-C` Re-Anchoring.
;;;
;;; Strictly ZERO C/FFI imports, ZERO OS mutexes, `< 360 LOC`.

(import :std/sync/atomic
        (only-in :clan/poo/object .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-uc-qps+ +interconnect-max-harvest-budget+
                 +interconnect-prov-file-shm+ +interconnect-prov-still-loopback+
                 +interconnect-status-ok+ interconnect-ep-post-doorbell!
                 interconnect-ep-harvest! interconnect-ep-write-slice! interconnect-ep-read-slice!)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
                 dock-blind-interconnect-port-capability!)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope
                 zero-trust-envelope-verify-verdict)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-envelope-bytes+ +staging-kind-sigma-cut+ +staging-kind-pd-capsule+
                 +staging-law3-risk-cap-mnats+ staging-bucket-frame-bytes
                 staging-bucket-tx-offset staging-bucket-rx-offset staging-bucket3-pingpong-offset
                 staging-compute-payload-fnv64 staging-pack-capsule-header!
                 staging-unpack-capsule-header staging-verify-capsule-frame
                 staging-capsule-hdr staging-capsule-hdr-payload-bytes
                 staging-capsule-hdr-commit-gen staging-capsule-hdr-risk-lcb-mnats
                 staging-capsule-hdr-fnv1a-64)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (only-in "../staging-transport/objects.ss"
                 staging-transport-endpoint staging-transport-endpoint-fast-ep
                 create-staging-transport-endpoint close-staging-transport-endpoint!
                 staging-write-capsule-into-endpoint!)
        "./types.ss" "./func.ss")

(export
  epistemic-federation-peer-create epistemic-federation-peer-close!
  epistemic-federation-advance-tombstone-epoch! epistemic-federation-publish-cutset-slab!
  epistemic-federation-publish-tail-journal! epistemic-federation-inject-torn-b3-inactive!
  epistemic-federation-poll-b3-slot epistemic-federation-ingest-b3-slab!
  epistemic-federation-cutset-complete? epistemic-federation-recover-after-sigkill!
  epistemic-federation-send-bucket1-cartridge! epistemic-federation-harvest-bucket1-frames!
  epistemic-federation-peer-stats EpistemicFederationExports EnableEpistemicFederation)

(declare (block) (standard-bindings) (extended-bindings))

(def +default-hmac-key-u64+ #x9E3779B97F4A7C15)

(def (epistemic-federation-peer-create
       (local-did : :string)
       shm-path:            (shm-path : :t := #f)
       vocab-digest:        (vdig : :integer := 248320)
       weight-merkle:       (wmerkle : :integer := 0)
       layout-digest:       (ldigest : :integer := 0)
       hmac-key:            (hkey : :integer := +default-hmac-key-u64+)
       eps-hw-milli:        (eps-hw : :fixnum := 15)
       tau-cert-mnats:      (tau-c : :fixnum := +staging-law3-risk-cap-mnats+)
       qp-limit:            (qpl : :fixnum := +interconnect-max-uc-qps+)) => epistemic-federation-peer
  (dock-blind-interconnect-port-capability!)
  (let* ((has-path? (and (string? shm-path) (fx> (string-length shm-path) 0)))
         (prov      (if has-path? +interconnect-prov-file-shm+ +interconnect-prov-still-loopback+))
         (ep        (create-staging-transport-endpoint prov (if has-path? shm-path #f) qpl)))
    (make-epistemic-federation-peer
      local-did ep vdig wmerkle ldigest hkey (fxmax 1 eps-hw) (fxmax 0 tau-c)
      0 0 0 1 0 0 0 #f
      (##still-copy (make-u8vector +staging-envelope-bytes+ 0))
      (##still-copy (make-u32vector +interconnect-max-harvest-budget+ 0))
      (##still-copy (make-u32vector +interconnect-max-harvest-budget+ 0))
      (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (epistemic-federation-peer-close! (peer : epistemic-federation-peer)) => :void
  (using (p peer :- epistemic-federation-peer)
    (close-staging-transport-endpoint! (:- p.staging-ep staging-transport-endpoint))) (void))

(def (epistemic-federation-advance-tombstone-epoch! (peer : epistemic-federation-peer) (target-epoch : :fixnum)) => :fixnum
  (using (p peer :- epistemic-federation-peer)
    (let ((nxt (fxmax p.tombstone-epoch target-epoch))) (set! p.tombstone-epoch nxt) nxt)))

(def (%write-b3-inactive-slot!
       (p : epistemic-federation-peer) (payload-u8 : :u8vector) (pay-len : :fixnum)
       (epoch-seq : :integer) (risk-mnats : :fixnum) (merkle-spine : :integer) (merkle-dirty : :integer)) => :integer
  (if (or (fx<= pay-len 0) (fx> pay-len qsm.+kgs4-bucket3-max-payload+) (fx> risk-mnats p.tau-cert-mnats))
    -1
    (let* ((nxt-slot (qsm.bucket3-inactive-pingpong-slot p.b3-active-slot))
           (nxt-gen  (+ p.b3-commit-gen 1)) (off (staging-bucket3-pingpong-offset nxt-slot))
           (fnv      (staging-compute-payload-fnv64 payload-u8 0 pay-len))
           (fast-ep  (staging-transport-endpoint-fast-ep (:- p.staging-ep staging-transport-endpoint))))
      (if (staging-write-capsule-into-endpoint!
            fast-ep p.hdr-scratch 0 off 3 +staging-kind-sigma-cut+ 0 0
            epoch-seq risk-mnats payload-u8 pay-len fnv merkle-spine merkle-dirty nxt-gen)
        (begin (set! p.b3-active-slot nxt-slot) (set! p.b3-commit-gen nxt-gen) nxt-gen)
        -1))))

(def (epistemic-federation-publish-cutset-slab!
       (peer : epistemic-federation-peer) (slab-u8 : :u8vector) risk-mnats: (risk : :fixnum := 10)) => :integer
  (using (p peer :- epistemic-federation-peer)
    (let ((hdr (qsm.gpu-cutset-parse-slab-header slab-u8)))
      (if (not (qsm.gpu-cutset-slab-header? hdr)) -1
        (using (h (:- hdr qsm.gpu-cutset-slab-header) :- qsm.gpu-cutset-slab-header)
          (let ((nxt-slot (qsm.bucket3-inactive-pingpong-slot p.b3-active-slot)))
            (if (not (qsm.bucket3-split-merkle-slab-admissible?
                       #t #t #t #t p.b3-active-slot nxt-slot h.slab-idx h.total-slabs
                       (u8vector-length slab-u8) risk p.tau-cert-mnats))
              -1
              (let ((gen (%write-b3-inactive-slot!
                           p slab-u8 (u8vector-length slab-u8) h.slab-idx risk h.merkle-spine-lo h.slab-fnv64)))
                (when (> gen 0) (atomic-fxbox-fetch-add! p.b3-slabs-pub-af 1 (memory-order release)))
                gen))))))))

(def (epistemic-federation-publish-tail-journal!
       (peer : epistemic-federation-peer) (j : epistemic-tail-journal) risk-mnats: (risk : :fixnum := 10)) => :integer
  (using (p peer :- epistemic-federation-peer)
    (let ((pay (pack-epistemic-tail-journal j)))
      (%write-b3-inactive-slot! p pay (u8vector-length pay)
        (epistemic-tail-journal-cut-pos j) risk (epistemic-tail-journal-merkle-spine-lo j) 0))))

(def (epistemic-federation-inject-torn-b3-inactive!
       (peer : epistemic-federation-peer) (pay-len : :fixnum := 4096)) => :integer
  (using (p peer :- epistemic-federation-peer)
    (let* ((torn-slot (qsm.bucket3-inactive-pingpong-slot p.b3-active-slot))
           (torn-gen  (+ p.b3-commit-gen 1)) (off (staging-bucket3-pingpong-offset torn-slot))
           (fast-ep   (staging-transport-endpoint-fast-ep (:- p.staging-ep staging-transport-endpoint)))
           (bad-pay   (make-u8vector (fxmax 64 pay-len) #xA5)))
      (staging-pack-capsule-header!
        p.hdr-scratch 0 3 +staging-kind-sigma-cut+ 0 (u8vector-length bad-pay) 0 0 10 0 0 #xDEADBEEFCAFEBABE torn-gen)
      (interconnect-ep-write-slice! fast-ep (fx+ off +staging-envelope-bytes+) bad-pay 0 (u8vector-length bad-pay))
      (interconnect-ep-write-slice! fast-ep off p.hdr-scratch 0 +staging-envelope-bytes+)
      torn-gen)))

(def (epistemic-federation-poll-b3-slot (peer : epistemic-federation-peer))
  (using (p peer :- epistemic-federation-peer)
    (let* ((fast-ep (staging-transport-endpoint-fast-ep (:- p.staging-ep staging-transport-endpoint)))
           (%probe-slot
             (lambda (sbit)
               (let ((hbuf (make-u8vector +staging-envelope-bytes+ 0)))
                 (if (not (fx= (interconnect-ep-read-slice! fast-ep (staging-bucket3-pingpong-offset sbit) hbuf 0 +staging-envelope-bytes+) 0))
                   (values #f 0 #f #f)
                   (let ((hdr (staging-unpack-capsule-header hbuf 0)))
                     (if (not hdr) (values #f 0 #f #f)
                       (using (h (:- hdr staging-capsule-hdr) :- staging-capsule-hdr)
                         (if (or (fx<= h.payload-bytes 0) (fx> h.payload-bytes qsm.+kgs4-bucket3-max-payload+)
                                 (<= h.commit-gen 0) (> h.risk-lcb-mnats p.tau-cert-mnats))
                           (values #f 0 #f #f)
                           (let ((pay (make-u8vector h.payload-bytes 0)))
                             (if (and (fx= (interconnect-ep-read-slice! fast-ep (fx+ (staging-bucket3-pingpong-offset sbit) +staging-envelope-bytes+) pay 0 h.payload-bytes) 0)
                                      (= (staging-compute-payload-fnv64 pay 0 h.payload-bytes) h.fnv1a-64))
                               (values #t (:- h.commit-gen :fixnum) pay #f)
                               (values #f (:- h.commit-gen :fixnum) #f #t))))))))))))
      (let-values (((ok0 g0 p0 torn0?) (%probe-slot 0))
                   ((ok1 g1 p1 torn1?) (%probe-slot 1)))
        (let ((skipped (fx+ (if torn0? 1 0) (if torn1? 1 0)))
              (pick    (qsm.bucket3-pingpong-takeover-select ok0 ok1 g0 g1)))
          (when (fx> skipped 0) (atomic-fxbox-fetch-add! p.torn-skipped-af skipped (memory-order release)))
          (cond ((fx= pick 1) (values 0 g0 p0 skipped))
                ((fx= pick 2) (values 1 g1 p1 skipped))
                (else         (values -1 0 #f skipped))))))))

;; Ingest a verified `'KGS4'` GPU cut-set slab into standby peer's Split-Merkle assembler.
(def (epistemic-federation-ingest-b3-slab!
       (peer : epistemic-federation-peer) (slab-u8 : :u8vector)) => :boolean
  (using (p peer :- epistemic-federation-peer)
    (let ((hdr (qsm.gpu-cutset-parse-slab-header slab-u8)))
      (if (not (qsm.gpu-cutset-slab-header? hdr))
        #f
        (using (h (:- hdr qsm.gpu-cutset-slab-header) :- qsm.gpu-cutset-slab-header)
          (if (or (and (not (= p.local-weight-merkle 0)) (not (= h.weight-merkle-lo p.local-weight-merkle)))
                  (and (not (= p.local-layout-digest 0)) (not (= h.layout-digest-u32 p.local-layout-digest))))
            #f
            (begin
              (when (or (not (vector? p.assembled-slabs))
                        (not (= p.assembled-spine h.merkle-spine-lo))
                        (not (fx= p.assembled-total h.total-slabs)))
                (set! p.assembled-spine h.merkle-spine-lo)
                (set! p.assembled-total h.total-slabs)
                (set! p.assembled-count 0)
                (set! p.assembled-slabs (make-vector h.total-slabs #f)))
              (let ((v (:- p.assembled-slabs :vector)))
                (unless (vector-ref v h.slab-idx)
                  (vector-set! v h.slab-idx slab-u8)
                  (set! p.assembled-count (fx+ p.assembled-count 1))
                  (atomic-fxbox-fetch-add! p.b3-slabs-rx-af 1 (memory-order release)))
                #t))))))))

(def (epistemic-federation-cutset-complete? (peer : epistemic-federation-peer)) => :boolean
  (using (p peer :- epistemic-federation-peer)
    (if (and (vector? p.assembled-slabs) (fx> p.assembled-total 0)
             (fx= p.assembled-count p.assembled-total))
      #t #f)))

;; Crash-safe post-`SIGKILL` takeover from `Bucket-3` Ping-Pong slots onto live standby GPU `prog`.
(def (epistemic-federation-recover-after-sigkill!
       (peer : epistemic-federation-peer) prog
       tombstone-epoch-opt: (tomb-ep-opt : :fixnum := -1)) => epistemic-takeover-outcome
  (using (p peer :- epistemic-federation-peer)
    (let-values (((rslot rgen pay skipped) (epistemic-federation-poll-b3-slot peer)))
      (if (or (fx< rslot 0) (not (u8vector? pay)))
        (make-epistemic-takeover-outcome #f 'no-valid-cut -1 0 skipped 0 0 '() p.tombstone-epoch #f)
        (let ((tj (unpack-epistemic-tail-journal (:- pay :u8vector))))
          (if (not (epistemic-tail-journal? tj))
            (make-epistemic-takeover-outcome #f 'bad-tail-journal rslot rgen skipped 0 0 '() p.tombstone-epoch #f)
            (using (j (:- tj epistemic-tail-journal) :- epistemic-tail-journal)
              (let-values (((exp-wm exp-ld) (qsm.gpu-prog-compute-checkpoint-fingerprint prog)))
                (let* ((w-ok? (if (= j.weight-merkle-lo exp-wm) #t #f))
                       (l-ok? (if (= j.layout-digest-u32 exp-ld) #t #f))
                       (c-ok? (and (epistemic-federation-cutset-complete? peer)
                                   (= p.assembled-spine j.merkle-spine-lo)))
                       (ntail (length j.tail-tokens))
                       (tomb  (fxmax p.tombstone-epoch (fxmax j.tomb-dred-epoch (fxmax 0 tomb-ep-opt))))
                       (plan  (qsm.bucket3-failover-replay-plan
                                c-ok? w-ok? l-ok? j.cut-pos (fx+ j.cut-pos ntail)
                                j.snap-dred-epoch tomb qsm.+kgs4-tail-replay-limit+)))
                  (if (fx= plan 0)
                    (make-epistemic-takeover-outcome
                      #f 'fail-closed-replay-plan rslot rgen skipped 0 ntail '() tomb #f)
                    (let* ((eff-ep (fxquotient (fx- plan 1) 256))
                           (tail-n (fxmodulo (fx- plan 1) 256))
                           (rrep   (qsm.gpu-cutset-reassemble-and-restore!
                                     prog (:- p.assembled-slabs :vector))))
                      (if (not (qsm.gpu-cutset-restore-report-ok? rrep))
                        (make-epistemic-takeover-outcome
                          #f (qsm.gpu-cutset-restore-report-status rrep)
                          rslot rgen skipped 0 tail-n '() eff-ep rrep)
                        (begin
                          (set! p.b3-active-slot rslot)
                          (set! p.b3-commit-gen rgen)
                          (set! p.tombstone-epoch eff-ep)
                          (atomic-fxbox-fetch-add! p.b3-takeovers-af 1 (memory-order release))
                          (make-epistemic-takeover-outcome
                            #t 'recovered rslot rgen skipped 0 tail-n j.tail-tokens eff-ep rrep))))))))))))))

;; ── Bucket-1 (`64 KiB`) Heterogeneous Two-Sort Lemma Cartridge TX/RX ──

;; Send a `Bucket-1` (`<= 65,472 B`) `EDVM` cartridge through the `32 MiB` `MAP_SHARED`
;; Staging Ring (`dir = 0` uses Bucket-1 TX region `A->B`, `dir = 1` uses RX region `B->A`).
(def (epistemic-federation-send-bucket1-cartridge!
       (peer : epistemic-federation-peer)
       (cart : epistemic-bucket1-cartridge)
       direction: (dir : :fixnum := 0)
       peer-slot: (pslot : :fixnum := 0)
       override-hmac-key: (okey : :t := #f)) => :boolean
  (using (p peer :- epistemic-federation-peer)
    (let* ((hkey  (if (integer? okey) okey p.hmac-key-u64))
           (pay   (pack-bucket1-epistemic-cartridge cart hkey))
           (plen  (u8vector-length pay)))
      (if (fx> plen qsm.+kgs4-bucket1-max-payload+)
        #f
        (let* ((slot    (fxand p.b1-tx-cursor 63))
               (_adv    (set! p.b1-tx-cursor (fx+ p.b1-tx-cursor 1)))
               (aoff    (if (fx= dir 0)
                          (staging-bucket-tx-offset 1 slot)
                          (staging-bucket-rx-offset 1 slot)))
               (fnv     (staging-compute-payload-fnv64 pay 0 plen))
               (fast-ep (staging-transport-endpoint-fast-ep (:- p.staging-ep staging-transport-endpoint)))
               (ticket  (fxior (fxarithmetic-shift-left (fxand dir 1) 16) slot)))
          (if (and (staging-write-capsule-into-endpoint!
                     fast-ep p.hdr-scratch 0 aoff 1 +staging-kind-pd-capsule+ pslot 0
                     (epistemic-bucket1-cartridge-epoch-gen cart)
                     (epistemic-bucket1-cartridge-claimed-risk-mnats cart)
                     pay plen fnv 0 0 0)
                   (fx= (interconnect-ep-post-doorbell!
                          fast-ep 1 pslot aoff (staging-bucket-frame-bytes 1) ticket)
                        +interconnect-status-ok+))
            (begin
              (atomic-fxbox-fetch-add! p.b1-sent-af 1 (memory-order release))
              #t)
            #f))))))

(def (%classify-b1-cartridge!
       (p : epistemic-federation-peer) (ec : epistemic-bucket1-cartridge)
       (plen : :fixnum) (mac-ok? : :boolean) (recv-margin-fn : :procedure)) => epistemic-bucket1-rx-verdict
  (using (c ec :- epistemic-bucket1-cartridge)
    (let* ((same-v? (= c.vocab-digest-u32 p.local-vocab-digest))
           (same-w? (and (= c.weight-merkle-lo p.local-weight-merkle)
                         (= c.layout-digest-u32 p.local-layout-digest)))
           (univ?   (eq? c.envelope-sort 'universal))
           (sv      (qsm.bucket1-heterogeneous-cartridge-verdict
                      univ? (epistemic-encoding->u32 c.encoding) plen mac-ok? c.claimed-risk-mnats p.tau-cert-mnats
                      same-v? same-w? #t #t qsm.+kgs4-margin-bias+ p.eps-hw-milli)))
      (cond
        ((fx= sv 0)
         (atomic-fxbox-fetch-add! p.b1-reject-drop-af 1 (memory-order release))
         (make-epistemic-bucket1-rx-verdict 'reject-drop 'firewall 0 0 ec))
        ((not univ?)
         (atomic-fxbox-fetch-add! p.b1-tier0-mount-af 1 (memory-order release))
         (make-epistemic-bucket1-rx-verdict 'mount-zero-gpu 'isomorphic 0 0 ec))
        (c.has-tier0-ascent?
         (let* ((aok? (verify-ascent-tier0-proof-bytes? c.prompt-utf8 c.lemma-utf8 c.ascent-proof-u8))
                (vsym (zero-trust-envelope-verify-verdict
                        'universal 1 c.encoding plen mac-ok? c.claimed-risk-mnats p.tau-cert-mnats
                        c.vocab-digest-u32 p.local-vocab-digest c.weight-merkle-lo p.local-weight-merkle
                        c.layout-digest-u32 p.local-layout-digest #t aok? 0 p.eps-hw-milli)))
           (atomic-fxbox-fetch-add!
             (if (eq? vsym 'mount-zero-gpu) p.b1-tier0-mount-af p.b1-slashed-af) 1 (memory-order release))
           (make-epistemic-bucket1-rx-verdict vsym 'tier-0-ascent 0 0 ec)))
        (else
         (let* ((probe-res (recv-margin-fn c.prompt-utf8 c.lemma-utf8))
                (seq-res?  (qsm.cross-vocab-seq-verify-result? probe-res))
                (rmargin   (if seq-res?
                             (qsm.cross-vocab-seq-verify-result-min-margin-milli (:- probe-res qsm.cross-vocab-seq-verify-result))
                             (:- probe-res :fixnum)))
                (waves-u   (if seq-res?
                             (qsm.cross-vocab-seq-verify-result-tokens-checked (:- probe-res qsm.cross-vocab-seq-verify-result))
                             1))
                (vsym      (if (and seq-res?
                                    (eq? (qsm.cross-vocab-seq-verify-result-verdict-sym (:- probe-res qsm.cross-vocab-seq-verify-result))
                                         'reject-drop))
                             'reject-drop
                             (zero-trust-envelope-verify-verdict
                               'universal 1 c.encoding plen mac-ok? c.claimed-risk-mnats p.tau-cert-mnats
                               c.vocab-digest-u32 p.local-vocab-digest c.weight-merkle-lo p.local-weight-merkle
                               c.layout-digest-u32 p.local-layout-digest #f #f rmargin p.eps-hw-milli))))
           (atomic-fxbox-fetch-add!
             (cond ((eq? vsym 'mount-zero-gpu) p.b1-tier1-mount-af)
                   ((eq? vsym 'tie-reanchor-one-wave) p.b1-tie-reanchor-af)
                   ((eq? vsym 'reject-drop) p.b1-reject-drop-af)
                   (else p.b1-slashed-af)) 1 (memory-order release))
           (make-epistemic-bucket1-rx-verdict vsym (if seq-res? 'tier-1-cross-vocab-seq 'tier-1-margin) waves-u rmargin ec)))))))

(def (epistemic-federation-harvest-bucket1-frames!
       (peer : epistemic-federation-peer)
       (recv-margin-fn : :procedure)
       budget: (budget : :fixnum := +interconnect-max-harvest-budget+)) => :list
  (using (p peer :- epistemic-federation-peer)
    (let* ((fast-ep (staging-transport-endpoint-fast-ep (:- p.staging-ep staging-transport-endpoint)))
           (lim     (fxmin budget +interconnect-max-harvest-budget+))
           (n       (:- (interconnect-ep-harvest! fast-ep lim p.cq-tickets p.cq-statuses) :fixnum))
           (flen    (staging-bucket-frame-bytes 1))
           (fbuf    (make-u8vector flen 0))
           (%drop!  (lambda ()
                      (atomic-fxbox-fetch-add! p.b1-reject-drop-af 1 (memory-order release))
                      (make-epistemic-bucket1-rx-verdict 'reject-drop 'firewall 0 0 #f))))
      (:- (let lp ((i 0) (acc '()))
            (if (fx>= i n) (reverse acc)
              (let* ((tkt  (u32vector-ref p.cq-tickets i))
                     (dir  (fxand (fxarithmetic-shift-right tkt 16) 1))
                     (slot (fxand tkt 63))
                     (aoff (if (fx= dir 0) (staging-bucket-tx-offset 1 slot) (staging-bucket-rx-offset 1 slot))))
                (if (or (not (fx= (interconnect-ep-read-slice! fast-ep aoff fbuf 0 flen) 0))
                        (not (eq? (staging-verify-capsule-frame fbuf 0 p.tau-cert-mnats) 'ok)))
                  (lp (fx+ i 1) (cons (%drop!) acc))
                  (let* ((khdr (:- (staging-unpack-capsule-header fbuf 0) staging-capsule-hdr))
                         (plen (staging-capsule-hdr-payload-bytes khdr))
                         (epay (subu8vector fbuf +staging-envelope-bytes+ (fx+ +staging-envelope-bytes+ plen))))
                    (let-values (((cart mac-ok?) (unpack-bucket1-epistemic-cartridge epay p.hmac-key-u64)))
                      (lp (fx+ i 1)
                          (cons (if (epistemic-bucket1-cartridge? cart)
                                  (%classify-b1-cartridge!
                                    p (:- cart epistemic-bucket1-cartridge) plen mac-ok? recv-margin-fn)
                                  (%drop!))
                                acc))))))))
          :list))))

(def (epistemic-federation-peer-stats (peer : epistemic-federation-peer)) => :list
  (using (p peer :- epistemic-federation-peer)
    `((active-slot-torn-reads . ,(atomic-fxbox-ref p.torn-reads-af (memory-order acquire)))
      (torn-slots-skipped     . ,(atomic-fxbox-ref p.torn-skipped-af (memory-order acquire)))
      (b3-slabs-published     . ,(atomic-fxbox-ref p.b3-slabs-pub-af (memory-order acquire)))
      (b3-slabs-received      . ,(atomic-fxbox-ref p.b3-slabs-rx-af (memory-order acquire)))
      (b3-takeovers           . ,(atomic-fxbox-ref p.b3-takeovers-af (memory-order acquire)))
      (b1-sent                . ,(atomic-fxbox-ref p.b1-sent-af (memory-order acquire)))
      (b1-tier0-mounted       . ,(atomic-fxbox-ref p.b1-tier0-mount-af (memory-order acquire)))
      (b1-tier1-mounted       . ,(atomic-fxbox-ref p.b1-tier1-mount-af (memory-order acquire)))
      (b1-tie-reanchors       . ,(atomic-fxbox-ref p.b1-tie-reanchor-af (memory-order acquire)))
      (b1-slashed             . ,(atomic-fxbox-ref p.b1-slashed-af (memory-order acquire)))
      (b1-rejected-drop       . ,(atomic-fxbox-ref p.b1-reject-drop-af (memory-order acquire)))
      (tombstone-epoch        . ,p.tombstone-epoch))))

(def EpistemicFederationExports
  (.o (feature := 'epistemic-federation)
      (epistemic-federation-peer-create := epistemic-federation-peer-create)
      (epistemic-federation-peer-close! := epistemic-federation-peer-close!)
      (epistemic-federation-publish-cutset-slab! := epistemic-federation-publish-cutset-slab!)
      (epistemic-federation-publish-tail-journal! := epistemic-federation-publish-tail-journal!)
      (epistemic-federation-ingest-b3-slab! := epistemic-federation-ingest-b3-slab!)
      (epistemic-federation-recover-after-sigkill! := epistemic-federation-recover-after-sigkill!)
      (epistemic-federation-send-bucket1-cartridge! := epistemic-federation-send-bucket1-cartridge!)
      (epistemic-federation-harvest-bucket1-frames! := epistemic-federation-harvest-bucket1-frames!)
      (epistemic-federation-peer-stats := epistemic-federation-peer-stats)))
(force-object EpistemicFederationExports)

(def (EnableEpistemicFederation (inherited :~ object?))
  (.o (:: self inherited) (epistemic-federation := EpistemicFederationExports)))
