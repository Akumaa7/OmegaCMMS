import { isSharedMotoristAccount } from "../_shared/motorist-access.ts";

const assert = (condition: boolean, message: string) => {
  if (!condition) throw new Error(message);
};

Deno.test("identifies the shared motorist account by username", () => {
  assert(isSharedMotoristAccount({ usuario: "motoristas", tipo_perfil: "mecanico" }), "reserved username must be protected");
});

Deno.test("identifies any account assigned the motorist profile", () => {
  assert(isSharedMotoristAccount({ usuario: "motoristas2", tipo_perfil: "motorista" }), "motorist profile must be protected");
});

Deno.test("does not block ordinary mechanic and administrator accounts", () => {
  assert(!isSharedMotoristAccount({ usuario: "wagner", tipo_perfil: "mecanico" }), "mechanic account was blocked");
  assert(!isSharedMotoristAccount({ usuario: "marcos", tipo_perfil: "administrador" }), "administrator account was blocked");
  assert(!isSharedMotoristAccount(null), "null identity should not be treated as a motorist");
});
