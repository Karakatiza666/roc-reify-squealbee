## Dialect types configured with plugins.
import Sb
import Tenancy

Dl2 :: {}.{
	tenant_cfg : Sb.Cfg
	tenant_cfg = Sb.cfg_of(Sb.pg, [Tenancy.plugin(["users"])])

	PgTenant :: {}.{
		config : {} -> Sb.Cfg
		config = |{}| Dl2.tenant_cfg
	}

	LiteTenant :: {}.{
		config : {} -> Sb.Cfg
		config = |{}| Sb.cfg_of(Sb.lite, [Tenancy.plugin(["users"])])
	}

	PgBroken :: {}.{
		config : {} -> Sb.Cfg
		config = |{}| Sb.cfg_of(Sb.pg, [Tenancy.broken])
	}
}
