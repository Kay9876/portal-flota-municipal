-- Local schema prerequisites for analytical and notification migrations.

-- Derived from supplied cloud schema; review before any shared deployment.

-- Not a complete schema reconciliation.

BEGIN;

CREATE SEQUENCE IF NOT EXISTS "public"."maintenance_folio_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

ALTER SEQUENCE "public"."maintenance_folio_seq" OWNER TO "postgres";

ALTER TABLE public.profiles ADD COLUMN "is_mechanic" boolean DEFAULT false NOT NULL;

ALTER TABLE public.profiles ADD COLUMN "is_kiosk" boolean DEFAULT false NOT NULL;

ALTER TABLE public.vehicles ADD COLUMN "is_in_maintenance" boolean DEFAULT false NOT NULL;

ALTER TABLE public.vehicles ADD COLUMN "status" "text" DEFAULT 'activo'::"text" NOT NULL;

ALTER TABLE public.vehicles ADD COLUMN "vehicle_price" numeric(12,2);

ALTER TABLE public.vehicles ADD COLUMN "purchase_date" "date";

ALTER TABLE public.vehicles ADD CONSTRAINT "vehicles_status_check" CHECK (("status" = ANY (ARRAY['activo'::"text", 'en_mantenimiento'::"text", 'fuera_de_servicio'::"text", 'decomisado'::"text"])));

ALTER TABLE public.vehicles ADD CONSTRAINT "vehicles_vehicle_price_nonnegative" CHECK ((("vehicle_price" IS NULL) OR ("vehicle_price" >= (0)::numeric)));

ALTER TABLE public.maintenance ADD COLUMN "folio" "text" DEFAULT ("nextval"('"public"."maintenance_folio_seq"'::"regclass"))::"text";

ALTER TABLE public.maintenance ADD COLUMN "status" "text" DEFAULT 'nueva'::"text" NOT NULL;

ALTER TABLE public.maintenance ADD COLUMN "category" "text";

ALTER TABLE public.maintenance ADD COLUMN "vehicle_usable" boolean;

ALTER TABLE public.maintenance ADD COLUMN "priority" "text" DEFAULT 'normal'::"text" NOT NULL;

ALTER TABLE public.maintenance ADD COLUMN "reporter_name" "text";

ALTER TABLE public.maintenance ADD COLUMN "reporter_phone" "text";

ALTER TABLE public.maintenance ADD COLUMN "department_id" bigint;

ALTER TABLE public.maintenance ADD COLUMN "photo_path" "text";

ALTER TABLE public.maintenance ADD COLUMN "scheduled_at" timestamp with time zone;

ALTER TABLE public.maintenance ADD COLUMN "assigned_to" "uuid";

ALTER TABLE public.maintenance ADD COLUMN "work_done" "text";

ALTER TABLE public.maintenance ADD COLUMN "mileage" integer;

ALTER TABLE public.maintenance ADD COLUMN "source" "text" DEFAULT 'interno'::"text" NOT NULL;

ALTER TABLE public.maintenance ADD COLUMN "created_by" "uuid";

ALTER TABLE public.maintenance ADD COLUMN "is_demo" boolean DEFAULT false NOT NULL;

ALTER TABLE public.maintenance ADD CONSTRAINT "maintenance_category_check" CHECK (("category" = ANY (ARRAY['gomas'::"text", 'frenos'::"text", 'motor'::"text", 'electrico'::"text", 'ac'::"text", 'golpe'::"text", 'otro'::"text"])));

ALTER TABLE public.maintenance ADD CONSTRAINT "maintenance_priority_check" CHECK (("priority" = ANY (ARRAY['normal'::"text", 'urgente'::"text"])));

ALTER TABLE public.maintenance ADD CONSTRAINT "maintenance_source_check" CHECK (("source" = ANY (ARRAY['publico'::"text", 'interno'::"text", 'papel'::"text"])));

ALTER TABLE public.maintenance ADD CONSTRAINT "maintenance_status_check" CHECK (("status" = ANY (ARRAY['nueva'::"text", 'agendada'::"text", 'en_taller'::"text", 'esperando_piezas'::"text", 'completada'::"text", 'cancelada'::"text"])));

ALTER TABLE public.key_register ADD COLUMN "user_department_id" bigint;

ALTER TABLE public.key_register ADD COLUMN "has_signature" boolean DEFAULT false NOT NULL;

ALTER TABLE public.key_register ADD COLUMN "scan_id" bigint;

ALTER TABLE public.key_register ADD COLUMN "source" "text" DEFAULT 'papel'::"text" NOT NULL;

ALTER TABLE public.key_register ADD COLUMN "return_unknown" boolean DEFAULT false NOT NULL;

ALTER TABLE public.key_register ADD COLUMN "created_by" "uuid" DEFAULT "auth"."uid"();

ALTER TABLE public.key_register ADD COLUMN "signature_path" "text";

ALTER TABLE public.key_register ADD COLUMN "is_demo" boolean DEFAULT false NOT NULL;

ALTER TABLE public.key_register ADD CONSTRAINT "key_register_source_check" CHECK (("source" = ANY (ARRAY['papel'::"text", 'manual'::"text"])));

ALTER TABLE public.key_register ADD CONSTRAINT "key_return_after_pickup" CHECK ((("key_handover" IS NULL) OR ("key_handover" >= "key_pickup")));

ALTER TABLE public.daily_register ADD COLUMN "user_department_id" bigint;

ALTER TABLE public.daily_register ADD COLUMN "is_demo" boolean DEFAULT false NOT NULL;

ALTER TABLE public.daily_register ADD CONSTRAINT "daily_arrival_after_departure" CHECK (("arrival_mileage" >= "departure_mileage"));

ALTER TABLE public.maintenance ALTER COLUMN start_date DROP NOT NULL;

ALTER TABLE public.vehicles ALTER COLUMN is_active SET DEFAULT true;

-- key_pickup remains nullable until legacy rows can be reviewed.

CREATE TABLE IF NOT EXISTS "public"."incident_reports" (
    "id" bigint NOT NULL,
    "reporter_name" "text" NOT NULL,
    "plate" "text" NOT NULL,
    "vehicle_id" bigint,
    "department_id" bigint,
    "reporter_department_id" bigint,
    "description" "text" NOT NULL,
    "status" "text" DEFAULT 'nuevo'::"text" NOT NULL,
    "created_by" "uuid" DEFAULT "auth"."uid"(),
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "incident_reports_description_check" CHECK ((("char_length"("description") >= 5) AND ("char_length"("description") <= 2000))),
    CONSTRAINT "incident_reports_plate_check" CHECK ((("char_length"("plate") >= 2) AND ("char_length"("plate") <= 20))),
    CONSTRAINT "incident_reports_reporter_name_check" CHECK ((("char_length"("reporter_name") >= 2) AND ("char_length"("reporter_name") <= 120))),
    CONSTRAINT "incident_reports_status_check" CHECK (("status" = ANY (ARRAY['nuevo'::"text", 'revisado'::"text"])))
);

ALTER TABLE "public"."incident_reports" OWNER TO "postgres";

ALTER TABLE "public"."incident_reports" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."incident_reports_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);

ALTER TABLE ONLY "public"."incident_reports"
    ADD CONSTRAINT "incident_reports_pkey" PRIMARY KEY ("id");

ALTER TABLE ONLY "public"."incident_reports"
    ADD CONSTRAINT "incident_reports_department_id_fkey" FOREIGN KEY ("department_id") REFERENCES "public"."departments"("id");

ALTER TABLE ONLY "public"."incident_reports"
    ADD CONSTRAINT "incident_reports_reporter_department_id_fkey" FOREIGN KEY ("reporter_department_id") REFERENCES "public"."departments"("id");

ALTER TABLE ONLY "public"."incident_reports"
    ADD CONSTRAINT "incident_reports_vehicle_id_fkey" FOREIGN KEY ("vehicle_id") REFERENCES "public"."vehicles"("id");

CREATE POLICY "incident_insert" ON "public"."incident_reports" FOR INSERT TO "authenticated", "anon" WITH CHECK (true);

ALTER TABLE "public"."incident_reports" ENABLE ROW LEVEL SECURITY;

CREATE POLICY "incident_select" ON "public"."incident_reports" FOR SELECT TO "authenticated" USING (((EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "auth"."uid"()) AND ("p"."is_admin" OR "p"."is_global_viewer")))) OR (EXISTS ( SELECT 1
   FROM "public"."user_permissions" "up"
  WHERE (("up"."user_id" = "auth"."uid"()) AND "up"."can_view_vehicle" AND ("up"."department_id" = ANY (ARRAY["incident_reports"."department_id", "incident_reports"."reporter_department_id"])))))));

CREATE POLICY "incident_update" ON "public"."incident_reports" FOR UPDATE TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "auth"."uid"()) AND ("p"."is_admin" OR "p"."is_mechanic")))));

GRANT ALL ON TABLE "public"."incident_reports" TO "anon";
GRANT ALL ON TABLE "public"."incident_reports" TO "authenticated";
GRANT ALL ON TABLE "public"."incident_reports" TO "service_role";

GRANT ALL ON SEQUENCE "public"."incident_reports_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."incident_reports_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."incident_reports_id_seq" TO "service_role";

ALTER TABLE ONLY "public"."daily_register"
    ADD CONSTRAINT "daily_register_user_department_id_fkey" FOREIGN KEY ("user_department_id") REFERENCES "public"."departments"("id");

ALTER TABLE ONLY "public"."key_register"
    ADD CONSTRAINT "key_register_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id");

ALTER TABLE ONLY "public"."key_register"
    ADD CONSTRAINT "key_register_scan_id_fkey" FOREIGN KEY ("scan_id") REFERENCES "public"."document_scans"("id");

ALTER TABLE ONLY "public"."key_register"
    ADD CONSTRAINT "key_register_user_department_id_fkey" FOREIGN KEY ("user_department_id") REFERENCES "public"."departments"("id");

ALTER TABLE ONLY "public"."maintenance"
    ADD CONSTRAINT "maintenance_assigned_to_fkey" FOREIGN KEY ("assigned_to") REFERENCES "auth"."users"("id");

ALTER TABLE ONLY "public"."maintenance"
    ADD CONSTRAINT "maintenance_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id");

ALTER TABLE ONLY "public"."maintenance"
    ADD CONSTRAINT "maintenance_department_id_fkey" FOREIGN KEY ("department_id") REFERENCES "public"."departments"("id");

GRANT ALL ON SEQUENCE "public"."maintenance_folio_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."maintenance_folio_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."maintenance_folio_seq" TO "service_role";

COMMIT;
