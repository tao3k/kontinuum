;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/silicon-channel
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Cross-Silicon Shannon Channel Dispatch & 2-Bank Ping-Pong SRAM Conservation.
;;; Composes directly over `Std.Contracts`'s `RateDistortionContractMixin.`
;;; (Shannon First Law) and `ThermodynamicContinuumMixin.` via `:clan/poo` open
;;; prototype inheritance—zero standalone wrapper layers, zero hardcoded silicon
;;; assumptions, zero C/FFI, zero mutexes.

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.))

(export
  SiliconChannelMixin.
  AppleUmaChannelProto.
  NvidiaHopperChannelProto.
  AscendDavinciChannelProto.
  (struct-out silicon-channel-verdict)
  (struct-out pingpong-sram-plan)
  silicon-padded-matrix-tiles
  silicon-vector-channel-cost
  silicon-matrix-channel-cost
  silicon-route-compute-channel
  silicon-plan-pingpong-superwave)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct silicon-channel-verdict
  ((compute-channel : :symbol) ;; 'asymmetric-vector-or-amx | 'ping-pong-matrix-or-cube
   (vector-cost     : :fixnum)
   (matrix-cost     : :fixnum)
   (routed-cost     : :fixnum)
   (cost-saved      : :fixnum)
   (below-knee?     : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#silicon-channel-verdict)

(defstruct pingpong-sram-plan
  ((admissible-zero-hbm? : :boolean)
   (pingpong-sram-bytes  : :fixnum)
   (uncolored-sram-bytes : :fixnum)
   (sram-bytes-saved     : :fixnum)
   (superwave-hbm-bytes  : :fixnum)
   (unfused-hbm-bytes    : :fixnum)
   (hbm-bytes-saved      : :fixnum)
   (shannon-channel-gain : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#pingpong-sram-plan)

(def (silicon-padded-matrix-tiles (m-eff : :fixnum) (tile-gran : :fixnum)) => :fixnum
  (if (fx<= tile-gran 0)
    m-eff
    (fxquotient (fx+ m-eff (fx- tile-gran 1)) tile-gran)))

(def (silicon-vector-channel-cost chan-proto (m-eff : :fixnum)) => :fixnum
  (fx* m-eff (:- (.@ chan-proto vector-cost-per-row) :fixnum)))

(def (silicon-matrix-channel-cost chan-proto (m-eff : :fixnum)) => :fixnum
  (fx+ (:- (.@ chan-proto matrix-wakeup-overhead) :fixnum)
       (fx* (silicon-padded-matrix-tiles
              m-eff (:- (.@ chan-proto tile-row-granularity) :fixnum))
            (:- (.@ chan-proto matrix-cost-per-tile) :fixnum))))

(def (silicon-route-compute-channel chan-proto (m-eff : :fixnum))
  => silicon-channel-verdict
  (let* ((vcost  (silicon-vector-channel-cost chan-proto m-eff))
         (mcost  (silicon-matrix-channel-cost chan-proto m-eff))
         (below? (fx< vcost (:- (.@ chan-proto matrix-wakeup-overhead) :fixnum))))
    (if (fx<= vcost mcost)
      (make-silicon-channel-verdict
        'asymmetric-vector-or-amx vcost mcost vcost (fx- mcost vcost) below?)
      (make-silicon-channel-verdict
        'ping-pong-matrix-or-cube vcost mcost mcost (fx- vcost mcost) #f))))

(def (silicon-plan-pingpong-superwave chan-proto
                                      (stages : :fixnum)
                                      (base-sram : :fixnum)
                                      (max-stage-sram : :fixnum)
                                      (act-bytes : :fixnum))
  => pingpong-sram-plan
  (let* ((budget   (:- (.@ chan-proto sram-budget-bytes) :fixnum))
         (spill-m  (:- (.@ chan-proto spill-penalty-mult) :fixnum))
         (pp-sram  (fx+ base-sram (fx* 2 max-stage-sram)))
         (unc-sram (fx+ base-sram (fx* stages max-stage-sram)))
         (s-saved  (if (fx> unc-sram pp-sram) (fx- unc-sram pp-sram) 0))
         (fits?    (fx<= pp-sram budget))
         (sw-hbm   (if fits? 0 (fx* (fx- pp-sram budget) spill-m)))
         (unf-hbm  (if (fx> stages 1) (fx* (fx* 2 (fx- stages 1)) act-bytes) 0))
         (h-saved  (if (fx> unf-hbm sw-hbm) (fx- unf-hbm sw-hbm) 0))
         (gain     (.call chan-proto shannon-compression-gain
                          (fxmax 1 unf-hbm) (fxmax 1 sw-hbm))))
    (make-pingpong-sram-plan
      (and fits? (fx= sw-hbm 0) (fx> unf-hbm 0))
      pp-sram
      unc-sram
      s-saved
      sw-hbm
      unf-hbm
      h-saved
      gain)))

;; Open POO extension contract inheriting Shannon First Law (`ShannonSourceChannelContractMixin.`
;; -> `RateDistortionContractMixin.`) and 5-Tier Thermodynamic Hierarchy (`ThermodynamicContinuumMixin.`).
(.def (SiliconChannelMixin. self [ThermodynamicContinuumMixin. ShannonSourceChannelContractMixin.])
  feature-name:           'edvm-silicon-shannon-channel
  implementation-name:    'shannon-channel-asymmetric-dispatch-and-pingpong-sram
  profile-tag:            'generic-shannon-silicon-channel
  sram-budget-bytes:      32768
  tile-row-granularity:   8
  matrix-wakeup-overhead: 96
  vector-cost-per-row:    10
  matrix-cost-per-tile:   24
  spill-penalty-mult:     6
  route-compute-channel:
    (lambda ((m-eff : :fixnum))
      (silicon-route-compute-channel self m-eff))
  plan-pingpong-superwave:
    (lambda ((stages : :fixnum) (base-sram : :fixnum)
             (max-stage-sram : :fixnum) (act-bytes : :fixnum))
      (silicon-plan-pingpong-superwave self stages base-sram max-stage-sram act-bytes)))

(.def (AppleUmaChannelProto. self [SiliconChannelMixin.])
  profile-tag:            'apple-uma-amx-metal
  sram-budget-bytes:      32768
  tile-row-granularity:   8
  matrix-wakeup-overhead: 96
  vector-cost-per-row:    10
  matrix-cost-per-tile:   24
  spill-penalty-mult:     6)

(.def (NvidiaHopperChannelProto. self [SiliconChannelMixin.])
  profile-tag:            'nvidia-hopper-wgmma
  sram-budget-bytes:      233472
  tile-row-granularity:   16
  matrix-wakeup-overhead: 128
  vector-cost-per-row:    12
  matrix-cost-per-tile:   28
  spill-penalty-mult:     8)

(.def (AscendDavinciChannelProto. self [SiliconChannelMixin.])
  profile-tag:            'ascend-davinci-aic-aiv
  sram-budget-bytes:      180224
  tile-row-granularity:   16
  matrix-wakeup-overhead: 140
  vector-cost-per-row:    12
  matrix-cost-per-tile:   32
  spill-penalty-mult:     8)

(force-object SiliconChannelMixin.)
(force-object AppleUmaChannelProto.)
(force-object NvidiaHopperChannelProto.)
(force-object AscendDavinciChannelProto.)
