"use client";

import React, { use } from "react";
import { MealDetailClient } from "@/components/meal-detail-client";

export default function MealDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = use(params);
  return <MealDetailClient id={id} />;
}
