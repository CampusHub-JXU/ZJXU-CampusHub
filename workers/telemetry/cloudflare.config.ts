export default {
  worker: {
    name: "jxuc-dau-worker",
    entrypoint: "src/index.js",
    compatibilityDate: "2025-01-01",
    domains: ["telemetry.fhfanshu.xyz"],
    env: {
      DB: {
        type: "d1",
        name: "jxuc-dau-db",
        id: "cac0a098-1040-4ac9-b0d8-6c83df3c7675",
      },
    },
  },
};
