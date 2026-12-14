using System.Collections.Generic;
using HarmonyLib;
using UnityEngine;
using WeaponType = WeaponSpecializationData.WeaponType;

namespace PoECoop.Patches
{
    // The inventory reuses one paperdoll. Own only the objects we create for it.
    [HarmonyPatch(typeof(MirrorCharacterUtils), nameof(MirrorCharacterUtils.LoadEquipment))]
    internal static class InventoryPreview
    {
        private static readonly List<GameObject> Roots = new List<GameObject>();
        private static EquipmentSet s_items;
        private static Equippable s_head, s_chest, s_neck;

        private static bool IsPreview(GameObject character) =>
            Plugin.IsMirroring && character != null && character == PE_Paperdoll.PaperdollCharacter
            && UIInventoryManager.Instance != null && UIInventoryManager.Instance.WindowActive();

        private static bool Prefix(GameObject character, EquipmentSet equipmentSet)
        {
            if (!IsPreview(character)) return true;

            // LoadCharacter calls twice, before Generate and after rebinding the skeleton.
            // ReloadEquipment also passes the paperdoll's own set back to this method.
            Equipment equipment = character.GetComponent<Equipment>();
            if (equipment == null || equipmentSet == null) return false;
            EquipmentSet items = equipment.CurrentItems;
            if (ReferenceEquals(items, equipmentSet) || (s_items != null && ReferenceEquals(items, s_items))) return false;
            Clear();
            s_items = items ?? (equipment.m_currentItems = new EquipmentSet());
            s_items.Head = s_head = Proxy(character, equipmentSet.Head);
            s_items.Chest = s_chest = Proxy(character, equipmentSet.Chest);
            s_items.Neck = s_neck = Proxy(character, equipmentSet.Neck);
            return false;
        }

        private static GameObject NewRoot(Transform parent, string name)
        {
            var root = new GameObject(name) { hideFlags = HideFlags.DontSave };
            root.SetActive(false);
            root.transform.SetParent(parent, false);
            root.layer = PE_Paperdoll.PaperdollLayer;
            Roots.Add(root);
            return root;
        }

        private static Equippable Proxy(GameObject doll, Equippable item)
        {
            if (item == null || item.Appearance == null) return null;
            var proxy = NewRoot(doll.transform, "Preview " + item.name).AddComponent<Equippable>();
            // Generate writes mesh visibility flags. Start with independent model inputs.
            AppearancePiece piece = item.Appearance;
            proxy.Appearance = new AppearancePiece
            {
                bodyPiece = piece.bodyPiece, armorType = piece.armorType, specialOverride = piece.specialOverride,
                modelVariation = piece.modelVariation, materialVariation = piece.materialVariation
            };
            return proxy;
        }

        private static void Clear()
        {
            if (s_items != null)
            {
                if (ReferenceEquals(s_items.Head, s_head)) s_items.Head = null;
                if (ReferenceEquals(s_items.Chest, s_chest)) s_items.Chest = null;
                if (ReferenceEquals(s_items.Neck, s_neck)) s_items.Neck = null;
            }
            s_items = null;
            s_head = s_chest = s_neck = null;
            foreach (GameObject root in Roots)
            {
                if (root == null) continue;
                root.SetActive(false);
                Object.Destroy(root);
            }
            Roots.Clear();
        }

        [HarmonyPatch(typeof(PE_Paperdoll), nameof(PE_Paperdoll.LoadCharacter))]
        private static class Load
        {
            private static void Prefix() => Clear();

            private static void Postfix(GameObject character)
            {
                GameObject doll = PE_Paperdoll.PaperdollCharacter;
                if (s_items == null || character == null || !IsPreview(doll)) return;
                Equipment equipment = character.GetComponent<Equipment>();
                EquipmentSet source = equipment != null ? equipment.CurrentItems : null;
                AnimationController rig = doll.GetComponent<AnimationController>();
                if (source == null || rig == null) return;
                Attach(rig, source.PrimaryWeapon, false);
                Attach(rig, source.SecondaryWeapon, true);
            }
        }

        // Entering level-up can close inventory without disabling the shared camera.
        [HarmonyPatch(typeof(UIInventoryManager), "Hide", typeof(bool))]
        private static class Hide
        {
            private static void Postfix(bool __result)
            {
                if (__result) Clear();
            }
        }

        [HarmonyPatch(typeof(PE_Paperdoll), nameof(PE_Paperdoll.DisableCamera))]
        private static class Close
        {
            private static void Prefix() => Clear();
        }

        [HarmonyPatch(typeof(PE_Paperdoll), "OnDestroy")]
        private static class Teardown
        {
            private static void Prefix() => Clear();
        }

        private static void Attach(AnimationController rig, Equippable item, bool offhand)
        {
            if (item == null) return;
            var prefab = item.Prefab as Equippable;
            if (prefab == null) return;
            PaperdollVariant variant = prefab.GetComponent<PaperdollVariant>();
            bool useVariant = variant != null && variant.VariantPrefab != null;
            Equippable model = useVariant ? variant.VariantPrefab : prefab;
            Shield shield = model.GetComponent<Shield>();
            if (shield == null && useVariant) shield = prefab.GetComponent<Shield>();
            bool arm = offhand && shield != null && shield.ShieldAttachType == Shield.AttachType.Arm;
            Weapon weapon = model as Weapon ?? prefab as Weapon;
            bool bow = weapon != null && (weapon.WeaponType == WeaponType.HuntingBow || weapon.WeaponType == WeaponType.WarBow);
            string socket = arm ? "LeftForeArm_Att" : offhand || bow ? "secondaryWeapon" : "primaryWeapon";
            Transform bone = rig.GetBoneTransform(socket + "Scaled", rig.transform);
            if (bone == null) bone = rig.GetBoneTransform(socket, rig.transform);
            if (bone == null) bone = rig.GetBoneTransform(offhand || bow ? HumanBodyBones.LeftHand : HumanBodyBones.RightHand);
            if (bone == null) return;

            GameObject root = NewRoot(bone, "Preview " + model.name);
            var nodes = new Dictionary<Transform, Transform>();
            CopyHierarchy(model.transform, root.transform, nodes);
            foreach (var pair in nodes) CopyMesh(pair.Key, pair.Value, nodes);

            Animator animator = null;
            Animator original = useVariant ? model.GetComponentInChildren<Animator>(true) : null;
            if (original != null)
            {
                animator = nodes[original.transform].gameObject.AddComponent<Animator>();
                animator.avatar = original.avatar;
                animator.runtimeAnimatorController = original.runtimeAnimatorController;
                animator.updateMode = AnimatorUpdateMode.UnscaledTime;
                animator.fireEvents = false;
            }

            // Invert the grip pose in model space, leaving the mesh and rig hierarchy intact.
            Transform grip = rig.GetBoneTransform(arm ? "l_foreArmWeapon" : "h_weapon", root.transform);
            if (grip == null && arm) grip = rig.GetBoneTransform("h_weapon", root.transform);
            if (grip != null)
            {
                Vector3 offset = root.transform.InverseTransformPoint(grip.position);
                root.transform.localRotation = Quaternion.Inverse(grip.rotation) * root.transform.rotation;
                root.transform.localPosition = -(root.transform.localRotation * offset);
            }
            root.SetActive(true);
            if (animator != null) animator.SetBool("Offhand", offhand);
        }

        // Build from render data only. No item scripts, colliders or physics are instantiated.
        private static void CopyHierarchy(Transform source, Transform parent, Dictionary<Transform, Transform> nodes)
        {
            var node = new GameObject(source.name) { layer = parent.gameObject.layer };
            node.transform.SetParent(parent, false);
            if (nodes.Count != 0)
            {
                node.transform.localPosition = source.localPosition;
                node.transform.localRotation = source.localRotation;
                node.transform.localScale = source.localScale;
                node.SetActive(source.gameObject.activeSelf);
            }
            nodes.Add(source, node.transform);
            foreach (Transform child in source) CopyHierarchy(child, node.transform, nodes);
        }

        private static void CopyMesh(Transform source, Transform target, Dictionary<Transform, Transform> nodes)
        {
            MeshFilter mesh = source.GetComponent<MeshFilter>();
            MeshRenderer renderer = source.GetComponent<MeshRenderer>();
            if (mesh != null && renderer != null)
            {
                target.gameObject.AddComponent<MeshFilter>().sharedMesh = mesh.sharedMesh;
                target.gameObject.AddComponent<MeshRenderer>().sharedMaterials = renderer.sharedMaterials;
            }
            SkinnedMeshRenderer skin = source.GetComponent<SkinnedMeshRenderer>();
            if (skin == null) return;
            Transform Map(Transform bone) => bone != null && nodes.TryGetValue(bone, out Transform copy) ? copy : null;
            var result = target.gameObject.AddComponent<SkinnedMeshRenderer>();
            result.sharedMesh = skin.sharedMesh;
            result.sharedMaterials = skin.sharedMaterials;
            result.rootBone = Map(skin.rootBone);
            result.bones = System.Array.ConvertAll(skin.bones, Map);
            result.localBounds = skin.localBounds;
        }
    }
}
