"use client";

import React, { createContext, useCallback, useContext, useEffect, useRef, useState } from "react";
import { useAuth } from "@/components/auth-provider";
import { DEFAULT_PROFILE, type ProfileId } from "@/lib/plate";
import {
  fetchProfilesByIds,
  getPref,
  listCaregiverLinks,
  listCloudMealsStrict,
  listLocalMeals,
  listPatientMeals,
  onLocalMealsChange,
  setPref,
  type CaregiverLink,
  type ProfileRow,
  type StoredMeal,
} from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

interface KinWhyDataValue {
  meals: StoredMeal[];
  profileId: ProfileId;
  setProfileId: React.Dispatch<React.SetStateAction<ProfileId>>;
  links: CaregiverLink[];
  followedPatients: CaregiverLink[];
  myCaregivers: CaregiverLink[];
  pendingInvite: CaregiverLink | null;
  profilesById: Record<string, ProfileRow>;
  patientMealsById: Record<string, StoredMeal[]>;
  patientLabels: Record<string, string>;
  setPatientLabel: (patientId: string, label: string) => void;
  patientNicknameTag: (patientId: string) => string | null;
  loading: boolean;
  loadFailed: boolean;
  reload: () => Promise<void>;
}

const KinWhyDataContext = createContext<KinWhyDataValue>({
  meals: [],
  profileId: DEFAULT_PROFILE,
  setProfileId: () => {},
  links: [],
  followedPatients: [],
  myCaregivers: [],
  pendingInvite: null,
  profilesById: {},
  patientMealsById: {},
  patientLabels: {},
  setPatientLabel: () => {},
  patientNicknameTag: () => null,
  loading: true,
  loadFailed: false,
  reload: async () => {},
});

export function KinWhyDataProvider({ children }: { children: React.ReactNode }) {
  const { user } = useAuth();
  const [meals, setMeals] = useState<StoredMeal[]>([]);
  const [profileId, setProfileId] = useState<ProfileId>(DEFAULT_PROFILE);
  const [links, setLinks] = useState<CaregiverLink[]>([]);
  const [profilesById, setProfilesById] = useState<Record<string, ProfileRow>>({});
  const [patientMealsById, setPatientMealsById] = useState<Record<string, StoredMeal[]>>({});
  const [patientLabels, setPatientLabels] = useState<Record<string, string>>({});
  const [loading, setLoading] = useState(true);
  const [loadFailed, setLoadFailed] = useState(false);
  const reloadSeqRef = useRef(0);
  const prevUserIdRef = useRef<string | null>(user?.id ?? null);

  const labelsPrefKey = `patientLabels:${user?.id ?? "guest"}`;

  const setPatientLabel = useCallback(
    (patientId: string, label: string) => {
      setPatientLabels((prev) => {
        const next = { ...prev };
        const clean = label.trim();
        if (clean) next[patientId] = clean;
        else delete next[patientId];
        setPref(labelsPrefKey, next);
        return next;
      });
    },
    [labelsPrefKey],
  );

  const patientNicknameTag = useCallback(
    (patientId: string): string | null => {
      const clean = (patientLabels[patientId] ?? "").trim();
      return clean ? `#${clean}` : null;
    },
    [patientLabels],
  );

  const reload = useCallback(async () => {
    const seq = ++reloadSeqRef.current;
    const activeUserId = user?.id ?? null;
    if (prevUserIdRef.current !== activeUserId) {
      prevUserIdRef.current = activeUserId;
      setMeals([]);
      setLinks([]);
      setProfilesById({});
      setPatientMealsById({});
      setLoading(true);
    }
    setProfileId(getPref<ProfileId>("plateProfile", DEFAULT_PROFILE));
    setPatientLabels(getPref<Record<string, string>>(labelsPrefKey, {}));
    const localAll = await listLocalMeals().catch(() => [] as StoredMeal[]);
    if (seq !== reloadSeqRef.current) return;
    const local = localAll.filter((m) => (m.ownerUserId ?? null) === activeUserId);
    const supabase = getSupabaseBrowserClient();

    if (!user || !supabase) {
      setMeals(local);
      setLinks([]);
      setProfilesById({});
      setPatientMealsById({});
      setLoadFailed(false);
      setLoading(false);
      return;
    }

    let cloud: StoredMeal[];
    try {
      cloud = await listCloudMealsStrict(supabase, user.id);
    } catch {
      if (seq !== reloadSeqRef.current) return;
      setLoadFailed(true);
      setLoading(false);
      return;
    }
    if (seq !== reloadSeqRef.current) return;

    const fetchedLinks = await listCaregiverLinks(supabase, user.id).catch(() => []);
    if (seq !== reloadSeqRef.current) return;

    const merged = new Map<string, StoredMeal>();
    for (const m of cloud) merged.set(m.id, m);
    for (const m of local) {
      const prev = merged.get(m.id);
      merged.set(m.id, prev ? { ...prev, ...m } : m);
    }
    setMeals(Array.from(merged.values()).sort((a, b) => b.createdAt - a.createdAt));
    setLinks(fetchedLinks);
    setLoadFailed(false);

    const peerIds = [user.id];
    const patientIds: string[] = [];
    for (const l of fetchedLinks) {
      if (l.patient_id) peerIds.push(l.patient_id);
      if (l.caregiver_id) peerIds.push(l.caregiver_id);
      if (l.status === "active" && l.caregiver_id === user.id) {
        patientIds.push(l.patient_id);
      }
    }

    const [profMap, patientEntries] = await Promise.all([
      fetchProfilesByIds(supabase, peerIds).catch(() => ({} as Record<string, ProfileRow>)),
      Promise.all(
        Array.from(new Set(patientIds)).map(async (pid) => {
          const pm = await listPatientMeals(supabase, pid).catch(() => []);
          return [pid, pm] as const;
        }),
      ),
    ]);

    if (seq !== reloadSeqRef.current) return;
    setProfilesById(profMap);
    const mine = profMap[user.id]?.plate_profile;
    if (mine) {
      setPref("plateProfile", mine);
      setProfileId(mine);
    }

    const pmMap: Record<string, StoredMeal[]> = {};
    for (const [pid, list] of patientEntries) pmMap[pid] = list;
    setPatientMealsById(pmMap);
    setLoading(false);
  }, [labelsPrefKey, user]);

  useEffect(() => {
    void reload();
    return onLocalMealsChange(() => {
      void reload();
    });
  }, [reload]);

  const followedPatients = user
    ? links.filter((l) => l.status === "active" && l.caregiver_id === user.id)
    : [];

  const myCaregivers = user
    ? links.filter((l) => l.status === "active" && l.patient_id === user.id)
    : [];

  const pendingInvite = user
    ? links.find((l) => l.status === "pending" && l.patient_id === user.id) ?? null
    : null;

  return React.createElement(
    KinWhyDataContext.Provider,
    {
      value: {
        meals,
        profileId,
        setProfileId,
        links,
        followedPatients,
        myCaregivers,
        pendingInvite,
        profilesById,
        patientMealsById,
        patientLabels,
        setPatientLabel,
        patientNicknameTag,
        loading,
        loadFailed,
        reload,
      },
    },
    children,
  );
}

export function useKinWhyData() {
  return useContext(KinWhyDataContext);
}
