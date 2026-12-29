;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Profile-Bundle KDT Installer Capability Slice
;;; (`std/contracts/profile-bundle-kdt-capability.ss`).
;;;
;;; Replaces the unsynchronized mutable `*profile-bundle-kdt-installer*` global
;;; in `runtime/substrate-actuators/profile-bundle.ss` with Kontinuum's native
;;; `:clan/poo/mop` capability protocol docked downward by
;;; `runtime/inference-engine/plan-policy.ss`.
;;;
;;; Proven in `RuntimeDiMopAndBuildSpecSafety.lean` (Theorems 1, 4) and
;;; `runtime_di_mop_and_build_spec_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  ProfileBundleKdtInstallerContract
  ProfileBundleKdtInstallerCap.
  make-profile-bundle-kdt-installer-capability
  profile-bundle-kdt-installer-capability?
  register-profile-bundle-kdt-installer-capability!
  unregister-profile-bundle-kdt-installer-capability!
  active-profile-bundle-kdt-installer-capability
  with-profile-bundle-kdt-installer-capability
  invoke-profile-bundle-kdt-install-cap!)

(declare (block) (standard-bindings) (extended-bindings))

(define-type ProfileBundleKdtInstallerContract
  (.mix (Record install-kdt-u32!: [ProcedureType])
        CapabilitySliceContract))

(.def (ProfileBundleKdtInstallerCap. self [CapabilitySliceBase.])
  feature-name: 'profile-bundle-kdt-installer-capability
  slice-name:   'runtime.profile-bundle-kdt
  .contract:    ProfileBundleKdtInstallerContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype ProfileBundleKdtInstallerCap.)))
      (qualifier policy-append)
      '(clos-mop-profile-bundle-kdt-installer
        atomic-release-acquire-publication
        scoped-actor-isolation))))

(def (make-profile-bundle-kdt-installer-capability (id : :symbol) %install-kdt-u32!)
  (let ((cap (.mix (.o provider-id:      id
                       registered?:      #t
                       install-kdt-u32!: %install-kdt-u32!)
                   ProfileBundleKdtInstallerCap.)))
    (.call cap .validate!)
    cap))

(def (profile-bundle-kdt-installer-capability? x) => :boolean
  (capability-slice-instance? x ProfileBundleKdtInstallerCap.))

(def (register-profile-bundle-kdt-installer-capability! cap)
  (unless (profile-bundle-kdt-installer-capability? cap)
    (error "register-profile-bundle-kdt-installer-capability!: expected ProfileBundleKdtInstallerCap." cap))
  (register-capability-slice! 'runtime.profile-bundle-kdt cap))

(def (unregister-profile-bundle-kdt-installer-capability!)
  (unregister-capability-slice! 'runtime.profile-bundle-kdt))

(def (active-profile-bundle-kdt-installer-capability)
  (active-capability-slice 'runtime.profile-bundle-kdt))

(def (with-profile-bundle-kdt-installer-capability cap thunk)
  (unless (profile-bundle-kdt-installer-capability? cap)
    (error "with-profile-bundle-kdt-installer-capability: expected ProfileBundleKdtInstallerCap." cap))
  (with-capability-slice 'runtime.profile-bundle-kdt cap thunk))

(def (invoke-profile-bundle-kdt-install-cap! words rule-count max-sram req0 gen expected-digest
                                             fallback-fn)
  (let ((cap (active-capability-slice 'runtime.profile-bundle-kdt)))
    (if cap
      ((.@ cap install-kdt-u32!) words rule-count max-sram req0 gen expected-digest)
      (fallback-fn words rule-count max-sram req0 gen expected-digest))))
