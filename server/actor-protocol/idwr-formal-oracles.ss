;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Oracle Formal Verification Mesh (Real `cbmc --z3` + `sysml -strict`),
;;; Closed-Loop Self-Learning `EMMU-MemTree` Consolidation & Live TCP `fast-rpc` Bridge
;;; (`server/actor-protocol/idwr-formal-oracles.ss`, `REQ-IDWR-16`, ADR-0081):
;;;
;;;   1. Real CBMC 6.11 `--z3` Formal Verifier Engine (`make-cbmc-verifier-engine`):
;;;      runs `/opt/homebrew/bin/cbmc --z3 --bounds-check --signed-overflow-check
;;;      --unsigned-overflow-check` concurrently alongside `clang` on Actor-Fanout cores,
;;;      parsing Z3 counterexamples into symbolic CDCL conflict tags (`'cbmc-overflow`,
;;;      `'cbmc-assertion-failure`, `'cbmc-bounds-violation`, `'cbmc-pointer-violation`).
;;;   2. Real SysML v2 Strict Validator Engine (`make-sysml-verifier-engine`):
;;;      runs `/opt/homebrew/bin/sysml -strict -no-record-cache -validate` on candidate specs.
;;;   3. Self-Learning `EMMU-MemTree` Consolidation (`memtree-journal-consolidate-episode!`):
;;;      enforces `REQ-IDWR-16` unanimous multi-oracle consensus & same-tenant isolation
;;;      before atomically appending a newly verified repair episode into the persistent
;;;      FNV-1a sealed `EMMU-MemTree` journal.
;;;   4. Live Loopback TCP Binary `fast-rpc` `OP_IDWR_DECIDE` Transport Bridge
;;;      (`spawn-idwr-tcp-bridge!`, `idwr-tcp-send-frame`, `stop-idwr-tcp-bridge!`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid host-process-resolve-executable host-process-run-capture)
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-wire
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-decode
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/actor-amb
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/actor-protocol/idwr-mesh-actor
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-transport-open-tcp-client host-transport-open-tcp-server)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-make host-thread-start!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address host-port-close! host-port-read-subu8vector! host-port-write-subu8vector!))

(export +idwr-tcp-max-frame-bytes+
        idwr-tcp-frame-length-valid?
        make-cbmc-verifier-engine
        make-sysml-verifier-engine
        memtree-journal-consolidate-episode!
        spawn-idwr-tcp-bridge!
        idwr-tcp-exchange-frame
        stop-idwr-tcp-bridge!
        idwr-tcp-teardown-fault-count
        reset-idwr-tcp-teardown-fault-count! idwr-formal-oracles-fault-count reset-idwr-formal-oracles-fault-count!)
(def *idwr-formal-oracles-fault-count* (make-atomic-fxbox 0)) (def (idwr-formal-oracles-fault-count) => :fixnum (atomic-fxbox-ref *idwr-formal-oracles-fault-count* (memory-order acquire))) (def (reset-idwr-formal-oracles-fault-count!) => :void (atomic-fxbox-set! *idwr-formal-oracles-fault-count* 0 (memory-order release)) (void)) (def (%idwr-formal-oracles-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *idwr-formal-oracles-fault-count* 1 (memory-order relaxed)) #f)

;;; =========================================================================
;;; 1. Pure-Scheme Process Output Helpers
;;; =========================================================================
(def (%substr? (hay : :string) (needle : :string)) => :boolean
  (rc-string-contains? hay needle))

(def (%drain-port-str port)
  (let lp ((acc '()))
    (let ((ln (read-line port)))
      (if (eof-object? ln)
        (let join ((xs (reverse acc)) (out ""))
          (if (null? xs) out (join (cdr xs) (string-append out (car xs) "\n"))))
        (lp (cons ln acc))))))

;;; =========================================================================
;;; 2. Real CBMC 6.11 `--z3` & SysML v2 Strict Formal Verification Oracles
;;; =========================================================================
(def (%classify-cbmc-output (out : :string)) => :symbol
  (cond
    ((%substr? out "arithmetic overflow") 'cbmc-overflow)
    ((%substr? out "array bounds")        'cbmc-bounds-violation)
    ((%substr? out "dereference failure") 'cbmc-pointer-violation)
    ((%substr? out "assertion")           'cbmc-assertion-failure)
    (else                                 'cbmc-verification-failed)))

(def +idwr-tcp-max-frame-bytes+ 1048576)

(def %oracle-tmp-seq (make-atomic-fxbox 0))

(def (%next-oracle-tmp-path (prefix : :string) (ci : :fixnum) (ext : :string)) => :string
  (let ((n (fx+ 1 (atomic-fxbox+/fetch! %oracle-tmp-seq 1 (memory-order acquire-release)))))
    (string-append prefix "_" (number->string (host-process-current-pid)) "_"
                   (number->string n) "_" (number->string ci) ext)))

(def (idwr-tcp-frame-length-valid? blen (max-bytes +idwr-tcp-max-frame-bytes+)) => :boolean
  (if (and (fixnum? blen)
           (fixnum? max-bytes)
           (fx> max-bytes 0)
           (fx<= max-bytes +idwr-tcp-max-frame-bytes+)
           (fx> blen 0)
           (fx<= blen max-bytes))
    #t #f))

(def (make-cbmc-verifier-engine eid cand-harness-fn
                                cbmc-path:   (cbin :? :string := #f)
                                include-dir: (inc #f)
                                tmp-prefix:  (tpre : :string := (runtime-scratch-path "kont_cbmc_cand")))
  (let ((resolved-cbin (or cbin (host-process-resolve-executable "cbmc") "cbmc")))
    (make-verifier-engine
      eid
      (lambda (_self _child ci _probs prov)
        (let* ((src  (cand-harness-fn ci prov))
               (path (%next-oracle-tmp-path tpre ci ".c"))
               (args (append '("--z3" "--bounds-check" "--signed-overflow-check" "--unsigned-overflow-check")
                             (if inc (list "-I" inc) '())
                             (list path))))
          (try
            (host-storage-call-with-output-file path (lambda (p) (display src p)))
            (let-values (((st out _to?)
                          (host-process-run-capture resolved-cbin args stderr-to-stdout?: #t)))
              (if (and (fx= st 0) (%substr? out "VERIFICATION SUCCESSFUL"))
                (values #t 'cbmc-z3-proven)
                (values #f (%classify-cbmc-output out))))
            (finally (when (host-storage-file-exists? path) (host-storage-delete-file path)))))))))

(def (make-sysml-verifier-engine eid cand-sysml-fn
                                 sysml-path: (sbin :? :string := #f)
                                 calc-expr:  (cexpr #f)
                                 tmp-prefix: (tpre : :string := (runtime-scratch-path "kont_sysml_cand")))
  (let ((resolved-sbin (or sbin (host-process-resolve-executable "sysml") "sysml")))
    (make-verifier-engine
      eid
      (lambda (_self _child ci _probs prov)
        (let* ((src  (cand-sysml-fn ci prov))
               (path (%next-oracle-tmp-path tpre ci ".sysml"))
               (args (append '("-strict" "-no-record-cache" "-validate")
                             (if cexpr (list "-calc" cexpr) '())
                             (list path))))
          (try
            (host-storage-call-with-output-file path (lambda (p) (display src p)))
            (let-values (((st out _to?)
                          (host-process-run-capture resolved-sbin args stderr-to-stdout?: #t)))
              (cond
                ((not (fx= st 0))
                 (values #f (if (%substr? out "syntax") 'sysml-syntax-error 'sysml-validation-error)))
                ((and cexpr (%substr? out "= false"))
                 (values #f 'sysml-audit-false))
                (else
                 (values #t 'sysml-strict-valid))))
            (finally (when (host-storage-file-exists? path) (host-storage-delete-file path)))))))))

;;; =========================================================================
;;; 3. Closed-Loop Self-Learning `EMMU-MemTree` Consolidation (`REQ-IDWR-16`)
;;; =========================================================================
(def (memtree-journal-consolidate-episode! (journal-path : :string)
                                           mesh-res
                                           (req-domain : :fixnum)
                                           (target-domain : :fixnum)
                                           (new-leaf-id : :fixnum)
                                           (label-tokens : :s32vector)
                                           parent-dep-node: (pdep #f))
  (let* ((ver?    (and (cdr (assq 'verified? mesh-res)) #t))
         (vnotes  (let ((vn (assq 'verifier-notes mesh-res))) (if vn (cdr vn) '())))
         (n-orac  (max 1 (length vnotes)))
         (all-ok  (if ver? 1 0)))
    (unless (idwr-multi-oracle-consolidate-admitted? n-orac all-ok req-domain target-domain 1 1)
      (error "REQ-IDWR-16 violated: refusing unverified or cross-tenant MemTree consolidation"
             n-orac all-ok req-domain target-domain))
    (let* ((j         (memtree-journal-load journal-path))
           (old-n     (cdr (assq 'num-nodes j)))
           (old-doms  (cdr (assq 'node-domains j)))
           (old-ret   (cdr (assq 'retracted-ids j)))
           (old-drv   (cdr (assq 'derivation-edges j)))
           (old-del   (cdr (assq 'delegations j)))
           (opt0      (cdr (assq 'opt0-absent j)))
           (old-meta  (cdr (assq 'meta-u32 j)))
           (old-lbl   (cdr (assq 'lbl-flat j)))
           (new-n     (fx+ old-n 1))
           (new-doms  (make-u32vector new-n 0))
           (new-meta  (make-u32vector (fx* new-n 6) 0))
           (old-l-len (s32vector-length old-lbl))
           (add-l-len (s32vector-length label-tokens))
           (new-lbl   (make-s32vector (fx+ old-l-len add-l-len) 0)))
      ;; Copy existing domains, metadata, and labels; increment root's `num_children` (meta[3]).
      (do ((i 0 (fx+ i 1))) ((fx= i old-n))
        (u32vector-set! new-doms i (u32vector-ref old-doms i)))
      (u32vector-set! new-doms old-n target-domain)
      (do ((i 0 (fx+ i 1))) ((fx= i (fx* old-n 6)))
        (u32vector-set! new-meta i (u32vector-ref old-meta i)))
      (u32vector-set! new-meta 3 (fx+ (u32vector-ref old-meta 3) 1))
      ;; Append new leaf metadata tuple: [is_leaf=1, leaf_id, first_child=0, num_children=0, off, len]
      (let ((base (fx* old-n 6)))
        (u32vector-set! new-meta base 1)
        (u32vector-set! new-meta (fx+ base 1) new-leaf-id)
        (u32vector-set! new-meta (fx+ base 2) 0)
        (u32vector-set! new-meta (fx+ base 3) 0)
        (u32vector-set! new-meta (fx+ base 4) old-l-len)
        (u32vector-set! new-meta (fx+ base 5) add-l-len))
      (do ((i 0 (fx+ i 1))) ((fx= i old-l-len))
        (s32vector-set! new-lbl i (s32vector-ref old-lbl i)))
      (do ((i 0 (fx+ i 1))) ((fx= i add-l-len))
        (s32vector-set! new-lbl (fx+ old-l-len i) (s32vector-ref label-tokens i)))
      (let ((new-drv (if pdep (cons (cons old-n pdep) old-drv) old-drv)))
        (memtree-journal-save! journal-path new-doms old-ret new-drv old-del
                               opt0 new-meta new-lbl new-n)
        `((consolidated? . #t)
          (new-node-idx  . ,old-n)
          (new-leaf-id   . ,new-leaf-id)
          (num-nodes     . ,new-n)
          (n-oracles     . ,n-orac))))))

;;; =========================================================================
;;; 4. Live Loopback TCP Binary `fast-rpc` `OP_IDWR_DECIDE` Transport Bridge
;;; =========================================================================
(def (%read-exact-u8 port (n : :fixnum))
  (let ((buf (make-u8vector n 0)))
    (let lp ((off 0))
      (if (fx>= off n)
        buf
        (let ((got (host-port-read-subu8vector! buf off n port)))
          (if (fx<= got 0)
            #f
            (lp (fx+ off got))))))))

(def (%read-framed-u8 port (max-bytes +idwr-tcp-max-frame-bytes+))
  (let ((hdr (%read-exact-u8 port 4)))
    (if (not hdr)
      #f
      (let* ((raw-hdr (+ (* (u8vector-ref hdr 0) 16777216)
                         (* (u8vector-ref hdr 1) 65536)
                         (* (u8vector-ref hdr 2) 256)
                         (u8vector-ref hdr 3)))
             (blen    (bitwise-and raw-hdr #x3fffffff)))
        (if (not (idwr-tcp-frame-length-valid? blen max-bytes))
          #f
          (let ((body (%read-exact-u8 port blen)))
            (if (not body)
              #f
              (let ((full (make-u8vector (fx+ 4 blen) 0)))
                (subu8vector-move! hdr 0 4 full 0)
                (subu8vector-move! body 0 blen full 4)
                (cons 'framed full)))))))))

;; Spawns a real loopback TCP listener serving length-prefixed binary `fast-rpc`
;; `OP_IDWR_DECIDE` (`opcode 16`) frames directly backed by a live `idwr-mesh-actor`.
;; Handler callback `(on-req decoded-alist) -> framed-reply-pair`.
;; Fail-closed frame length cap (`ADR-0176`, `REQ-JPROTO-89`): rejects zero or
;; oversized frames BEFORE heap allocation (`<= +idwr-tcp-max-frame-bytes+`).
(def %idwr-tcp-teardown-faults (make-atomic-fxbox 0))

(def (idwr-tcp-teardown-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %idwr-tcp-teardown-faults (memory-order acquire)) :fixnum))

(def (reset-idwr-tcp-teardown-fault-count!) => :void
  (atomic-fxbox-set! %idwr-tcp-teardown-faults 0 (memory-order release))
  (void))

(def (%idwr-tcp-teardown-step! (thunk : :procedure)) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %idwr-tcp-teardown-faults 1 (memory-order relaxed))
      (void))
    (lambda ()
      (thunk)
      (void))))

(def (spawn-idwr-tcp-bridge! (port-num : :fixnum) on-req-fn
                             max-frame-bytes: (max-bytes : :fixnum := +idwr-tcp-max-frame-bytes+))
  (let* ((cap     (if (and (fx> max-bytes 0) (fx<= max-bytes +idwr-tcp-max-frame-bytes+))
                    max-bytes
                    +idwr-tcp-max-frame-bytes+))
         (srv     (host-transport-open-tcp-server (list port-number: port-num
                                         local-address: (host-default-loopback-address)
                                         reuse-address: #t)))
         (run-box (make-atomic-fxbox 1))
         (th      (host-thread-make
                    (lambda ()
                      (let loop ()
                        (when (fx= (atomic-fxbox-ref run-box (memory-order acquire)) 1)
                          (let ((conn (with-catch %idwr-formal-oracles-record-fault-false! (lambda () (read srv)))))
                            (when (and conn (port? conn))
                              (try
                                (let ((req-frame (%read-framed-u8 conn cap)))
                                  (when req-frame
                                    (let* ((dec (decode-idwr-mesh-fast-rpc "tcp-peer" req-frame))
                                           (rep (on-req-fn dec))
                                           (raw (cdr rep)))
                                      (host-port-write-subu8vector! raw 0 (u8vector-length raw) conn)
                                      (force-output conn))))
                                (finally (%idwr-tcp-teardown-step! (lambda () (host-port-close! conn)))))
                              (loop))))))
                    (list 'kont-idwr-tcp-bridge port-num))))
    (host-thread-start! th)
    (vector srv run-box th port-num)))

(def (idwr-tcp-exchange-frame (port-num : :fixnum) req-framed-pair
                              max-frame-bytes: (max-bytes : :fixnum := +idwr-tcp-max-frame-bytes+))
  (let ((conn (host-transport-open-tcp-client (list server-address: (host-default-loopback-address) port-number: port-num))))
    (try
      (let ((raw (cdr req-framed-pair)))
        (host-port-write-subu8vector! raw 0 (u8vector-length raw) conn)
        (force-output conn))
      (let ((rep (%read-framed-u8 conn max-bytes)))
        (unless rep (error "idwr-tcp-exchange-frame: truncated or oversized TCP reply"))
        (decode-idwr-mesh-fast-rpc (host-default-loopback-address) rep))
      (finally (%idwr-tcp-teardown-step! (lambda () (host-port-close! conn)))))))

(def (stop-idwr-tcp-bridge! bridge)
  (atomic-fxbox-set! (vector-ref bridge 1) 0 (memory-order release))
  (%idwr-tcp-teardown-step! (lambda () (host-port-close! (vector-ref bridge 0))))
  (%idwr-tcp-teardown-step! (lambda () (host-thread-join! (vector-ref bridge 2) 1.0)))
  'stopped)
