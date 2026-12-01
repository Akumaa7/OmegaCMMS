export type AccessIdentity = {
  usuario?: string | null;
  tipo_perfil?: string | null;
} | null | undefined;

/** Protect the shared driver credential from generic account-management actions. */
export const isSharedMotoristAccount = (access: AccessIdentity): boolean =>
  access?.usuario === "motoristas" || access?.tipo_perfil === "motorista";
