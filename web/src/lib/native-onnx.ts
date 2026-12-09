"use client";

import { Capacitor, registerPlugin } from "@capacitor/core";

export interface NativeOnnxWarmupResult {
  version: string;
  provider: string;
}

export interface NativeOnnxAnalyzeResult {
  classAreas: Record<string, number>;
  foodProb: number;
  overlayPngBase64: string;
  modelVersion: string;
  provider: string;
  ms: number;
}

interface KinWhyONNXPluginInterface {
  warmup(): Promise<NativeOnnxWarmupResult>;
  analyze(options: { imageBase64: string }): Promise<NativeOnnxAnalyzeResult>;
}

const KinWhyONNX = registerPlugin<KinWhyONNXPluginInterface>("KinWhyONNX");

export function isNativeOnnxAvailable(): boolean {
  return (
    typeof window !== "undefined" &&
    Capacitor.isNativePlatform() &&
    Capacitor.getPlatform() === "android"
  );
}

export function nativeOnnxWarmup(): Promise<NativeOnnxWarmupResult> {
  return KinWhyONNX.warmup();
}

export function nativeOnnxAnalyze(imageBase64: string): Promise<NativeOnnxAnalyzeResult> {
  return KinWhyONNX.analyze({ imageBase64 });
}
