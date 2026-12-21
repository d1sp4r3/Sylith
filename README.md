# Sylith

Типизированные компоненты для Roblox и Luau. Мир управляет сущностями, а сервер может реплицировать мир всем игрокам или выбранной группе. Клиент может создавать собственные локальные миры.

## Установка из исходников

В корне потребляющего проекта установи через Wally четыре зависимости под именами из [wally.toml](wally.toml). Оставь по одной копии каждой библиотеки на игру. Запусти генерацию типов Wally для пакетов проекта.

В этом примере исходники Sylith находятся в `vendor/Sylith`. Добавь эти узлы в дерево Rojo. Если проект использует Rogen, редактируй его конфигурацию.

```json
{
  "ReplicatedStorage": {
    "Packages": {
      "$path": "Packages",
      "Sylith": { "$path": "vendor/Sylith/default.project.json" }
    }
  },
  "ServerScriptService": {
    "SylithServer": { "$path": "vendor/Sylith/src/server" }
  }
}
```

[Точка входа](src/shared/init.luau) берёт общие модули из `src/shared`. Rojo добавляет к ней адаптер из `src/client`, который загружается на клиенте при вызове `Sylith.Start()`. Серверные модули из `src/server` монтируются отдельно. Для серверной репликации нужен отдельный узел `ServerScriptService.SylithServer`. Сервер находит общий модуль по `ReplicatedStorage.Packages.Sylith`. Исходные папки игровых компонентов можно называть и размещать произвольно.

```lua
--!strict
const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Sylith = require(ReplicatedStorage.Packages.Sylith)

const Level = Sylith.Define({
    Name = "Level",
    CreateState = function()
        return { Current = 1 }
    end,
}):Bind()

const world = Sylith.CreateWorld("LocalDemo")
const level = world:CreateEntity():AddComponent(Level)
const disconnect = level.State.Current.Changed(function(current, previous)
    print(previous, current)
end)
level.State.Current(function(value: number)
    return value + 1
end)
disconnect()
world:Destroy()
```

## Разработка и проверка

Запусти в корне Sylith с установленными Rokit и Node.js.

```sh
rokit install
npm run deps
npm test
```

Команда `npm run deps` устанавливает зависимости и генерирует экспорт типов через wally-package-types. Команда `npm test` собирает `target/SylithTests.rbxlx`. Открой его в Studio и запусти Play с одним клиентом. В Output ожидаются `[Sylith Server] 9/9 passed`, `[Sylith Client] 4/4 passed` и `Replicated Health verified`. В тестовый плейс входят только пакет, зависимости, тестовые компоненты и сценарии проверок.

## Типы и локальные параметры

`Sylith.Entity`, `Sylith.World` (также `GameWorld`), `Sylith.Context` и `Sylith.Scope` экспортируются из основного модуля. Контекст содержит Entity, World, Key и Scope.

```lua
const Methods = {}
type State = { Current: number }
type Self = Sylith.Self<State, typeof(Methods), { _initial: number }>

function Methods.Init(self: Self)
    self._initial = self.State.Current()
end

function Methods.HasChanged(self: Self): boolean
    return self.State.Current() ~= self._initial
end
```

Третий параметр Self описывает приватные поля и может быть опущен. Четвёртый параметр задаёт тип `self.Root.Props`, например `Sylith.Self<State, typeof(Methods), Private, Props?>`. Указывай опциональный тип для зеркал и компонентов, которые можно создать без Props. По умолчанию используется `unknown`. Для компонентов без состояния можно описать только `read Root: Sylith.Context` в собственном типе реализации.

В 0.2.0 Props доступны только на стороне создания. В них допустимы Instance и функции. При создании зеркала клиент получает снимок State и `Props == nil`. Для потенциальных зеркал через Bind и WithClient анализатор требует проверку Props. На локальном экземпляре параметры сохраняются. Перенеси нужные клиенту публичные значения в CreateState. Секреты оставляй в серверном коде и локальных Props.

## Ссылки на объекты

`Sylith.InstanceReference.Acquire(instance)` возвращает ID. Каждому Acquire соответствует один Release(instance), включая повторное получение той же ссылки. Для автоматической очистки добавь вызов Release в Scope. GetId(instance) возвращает идентификатор и признак удалённой привязки. Get(id) на обеих сторонах возвращает доступный в DataModel объект или nil. На клиенте Observe(id, callback) отслеживает изменения доступности реплицируемой ссылки и возвращает функцию отписки. Первое значение прочитай через Get. Для передачи ссылки клиенту помести в State только серверный ID.

## Руководство по API

Начни с [примера Stamina](#пример-stamina). При создании нового компонента проверь [контракт](#контракт-компонента) и [проверки](#проверка-изменений). Для поиска передавай то же определение, которое зарегистрировал загрузчик на этой стороне. Повторный вызов `:Bind()` создаёт новое определение даже при том же имени.

| Задача | Что использовать |
| --- | --- |
| Только локальная логика | Модуль на нужной стороне, `Sylith.Define({...}):Bind()`, без `Replicated` |
| Сервер меняет состояние, клиент только читает | Общий шаблон с `Replicated = true`, серверный `:WithServer(methods)`, клиентский `:Bind()` |
| Обе стороны имеют свои методы | Один шаблон, два модуля входа с `:WithServer(...)` и `:WithClient(...)` |
| Вызвать другой компонент | [Обязательная зависимость или поиск](#зависимости-и-ключи) |
| Реагировать на изменение данных | [State](#состояние) |
| Передать запрос или эффект | [Network](#сеть) |
| Обновлять много экземпляров | [Systems](#системы) |

## Пример Stamina

Задача — выдать запас выносливости каждому персонажу, списывать его на сервере и обновлять интерфейс на клиенте. Ниже три модуля и проверочный серверный скрипт. Все четыре блока можно копировать отдельно.

```text
src/features/components/Stamina/
├── shared/Stamina.luau
├── server/StaminaComponent.luau
└── client/StaminaComponent.luau
```

В примере общий код попадает в `ReplicatedStorage.Shared.features.components`, серверный в `ServerScriptService.features.components`, клиентский в `StarterPlayer.StarterPlayerScripts.features.components`. Во время игры клиент работает с копией в `Players.LocalPlayer.PlayerScripts`. Серверные реализации храни вне общего дерева.

### 1. shared/Stamina.luau

`Define` возвращает шаблон. Тип первого аргумента `CreateState` определяет `Props` при добавлении, результат — поля состояния. Для каждого нового локального экземпляра возвращай отдельную таблицу.

```lua
--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Sylith = require(ReplicatedStorage.Packages.Sylith)

export type State = { Current: number, Maximum: number }

return Sylith.Define({
	Name = "Stamina",
	Replicated = true,
	CreateState = function(props: { Maximum: number }): State
		assert(props.Maximum > 0 and props.Maximum < math.huge, "Invalid maximum")
		return { Current = props.Maximum, Maximum = props.Maximum }
	end,
})
```

### 2. server/StaminaComponent.luau

Модуль возвращает готовое определение. Внутри методов `self` указывает на реализацию конкретного экземпляра. Тип `Self` описывает только используемые поля. Возвращаемый `boolean` здесь означает результат локальной проверки на сервере.

```lua
--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Sylith = require(ReplicatedStorage.Packages.Sylith)
const Stamina = require(ReplicatedStorage.Shared.features.components.Stamina.Stamina)

const StaminaServer = {}
type Self = setmetatable<{
	read State: Sylith.State<Stamina.State>,
}, { __index: typeof(StaminaServer) }>

function StaminaServer.TrySpend(self: Self, amount: number): boolean
	const current = self.State.Current()
	if not (amount > 0 and amount <= current) then
		return false
	end
	self.State.Current(current - amount)
	return true
end

return Stamina:WithServer(StaminaServer)
```

### 3. client/StaminaComponent.luau

При первом отображении прочитай текущее значение. Подписка получает последующие изменения. В реальном интерфейсе обновляй шкалу вместо `print`.

```lua
--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Sylith = require(ReplicatedStorage.Packages.Sylith)
const Stamina = require(ReplicatedStorage.Shared.features.components.Stamina.Stamina)

const StaminaClient = {}
type Self = setmetatable<{
	read State: Sylith.State<Stamina.State>,
}, { __index: typeof(StaminaClient) }>

function StaminaClient.Start(self: Self)
	print("Initial stamina", self.State.Current())
	self.State.Current.Changed(function(current, previous)
		print("Stamina", previous, "->", current)
	end)
end

return Stamina:WithClient(StaminaClient)
```

### 4. Серверный запуск

Для проверки создай временный `src/startup/StaminaDemo.server.luau`. На клиенте должен выполняться обычный `Sylith.Start` с папкой клиентских определений. В существующей игре повторный вызов для уже загруженных модулей можно опустить.

```lua
--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const ServerScriptService = game:GetService("ServerScriptService")
const Sylith = require(ReplicatedStorage.Packages.Sylith)
const Stamina = require(ServerScriptService.features.components.Stamina.StaminaComponent)

Sylith.Start(ServerScriptService.features.components)
const world = Sylith.CreateWorld("StaminaDemo", { Replicate = true })
const entity = world:CreateEntity()
const stamina = entity:AddComponent(Stamina, { Props = { Maximum = 100 } })
assert(stamina.Server:TrySpend(25), "Expected a successful spend")
assert(not stamina.Server:TrySpend(90), "Overdraft accepted")
assert(stamina.State.Current() == 75, "Unexpected balance")
```

Ожидание — остаток 75, второе списание отклонено. Клиент может сразу получить 75 либо увидеть переход со 100 до 75. Для проверки подписки вызови `stamina.Server:TrySpend(15)` после подключения клиента. Новый остаток — 60. По завершении теста вызови `world:Destroy()` или останови Play.

В игре добавь компонент к уже созданной Entity персонажа. Отдельный мир для каждой новой механики не требуется.

## Контракт компонента

[Sylith](src/shared/init.luau) → [Component](src/shared/Component.luau) → [makeBind](src/shared/makeBind.luau) → [Entity](src/shared/Entity.luau).

| Значение | Как получить | Назначение |
| --- | --- | --- |
| Шаблон | `Sylith.Define(configuration)` | Описывает один вид компонента |
| Определение | `template:Bind()`, `template:WithServer(methods)` или `template:WithClient(methods)` | Передаётся в AddComponent, GetComponent, RemoveComponent, Requires, Query и Systems |
| Экземпляр | `entity:AddComponent(definition, options)` | Конкретные данные, методы и время жизни |
| Реализация | `instance.Shared`, `instance.Server` или `instance.Client` | Вызов метода через `:` передаёт эту реализацию как `self` |

**Сохраняй идентичность определения.** Возвращай его один раз из модуля и делай `require` этого же модуля во всех потребителях на данной стороне. Повторный `:Bind()` создаёт другое определение. Одинаковое `Name` не делает их взаимозаменяемыми. На разных сторонах совпадать должно сетевое имя.

- `Name` — уникальная непустая строка в реестре стороны. `Shared` — таблица общих методов. `CreateState`, `Shared`, `Requires`, `Network` и `Replicated` задаются по необходимости.
- `self.Root` — экземпляр. У него есть `Name`, `Entity`, `World`, `Key`, `Scope`, а также `Props`, `State`, `Dependencies`, `Network` и реализации согласно конфигурации. `self.State` и `self.Root.State` ссылаются на один объект. Без `CreateState` состояния нет.
- `Shared` запускается локально на каждой стороне, где он подключён. `Server` на клиенте и `Client` на сервере не являются сетевыми прокси. Общие методы вызывай через `self.Root.Shared`.
- Таблицы методов разделяются между экземплярами. Не клади в них изменяемые данные персонажа. Локальные соединения и таймеры можно держать в замыкании `Start` с очисткой через `Scope`.
- Для типов используй `--!strict`, `Sylith.State<Data>`, `Sylith.GameWorld`, `Sylith.WorldOptions` и при необходимости `Entity.Entity` из модуля Entity. Прямой импорт готового определения сохраняет конкретные методы. Динамический поиск через реестр теряет эту детализацию.

### Загрузка

Вызови `Sylith.Start(...)` в стартовом скрипте каждой стороны. Передавай папки с определениями этой стороны и общими определениями либо готовые ModuleScript. [ComponentLoader](src/shared/ComponentLoader.luau) ищет потомков с именами на `Component`. Явно переданный ModuleScript проверяется независимо от суффикса. Шаблон и вспомогательные модули не должны случайно попасть под этот фильтр.

Повторный Start допускает новые корни. Клиентская репликация запускается один раз. [ComponentRegistry](src/shared/ComponentRegistry.luau) доступен через `Sylith.ComponentRegistry` с методами `Register`, `Get`, `Has`, `GetAll` через точку. Повторная регистрация другого определения под тем же именем вызывает ошибку.

## Зависимости и ключи

Если требование обязательно, укажи его в `Requires` при создании шаблона. Значение — готовое определение нужной стороны. Имена слотов выбираешь сам. Следующий фрагмент продолжает серверный пример.

```lua
const Sprint = Sylith.Define({
	Name = "Sprint",
	Requires = { Primary = Stamina, Reserve = Stamina },
}):Bind()

const reserve = entity:AddComponent(Stamina, {
	Key = "Reserve",
	Props = { Maximum = 50 },
})
const sprint = entity:AddComponent(Sprint, {
	Dependencies = { Primary = stamina, Reserve = reserve },
})
assert(sprint.Dependencies.Reserve.State.Current() == 50, "Wrong reserve")
entity:RemoveComponent(Stamina, "Reserve")
assert(not entity:HasComponent(Sprint), "Dependent survived")
assert(entity:HasComponent(Stamina), "Removed the other pool")
```

- По умолчанию ключ равен `"Default"`. Без обязательных Props можно передать ключ строкой. Пара `Name + Key` занята до удаления экземпляра.
- Сначала добавь зависимости. Sylith выбирает единственный подходящий экземпляр на той же Entity. При нескольких кандидатах передай экземпляр явно в `Dependencies`. Чужая Entity, неверное определение и удалённый экземпляр отклоняются.
- Удаление зависимости каскадно удаляет её потребителей. Удаление потребителя сохраняет зависимости. Для необязательной связи используй `self.Root.Entity:GetComponent(definition, key)` и проверяй результат на `nil`.
- Для реплицируемой цепочки зарегистрируй все её определения на обеих сторонах и пометь каждое `Replicated = true`. Если нужны разные определения по сторонам, собирай `Requires` с правильными ссылками на каждой стороне. Избегай циклических `require`.

## Жизненный цикл

1. `AddComponent` разрешает зависимости, создаёт scope, состояние и реализации, добавляет экземпляр в индекс и вызывает `ComponentAdded`.
2. Новая Entity автоматически запускается через `task.defer`. Собери начальные компоненты без ожиданий или вызови `entity:Start()` явно после сборки. На запущенной Entity хуки могут выполниться до возврата из `AddComponent`.
3. Для начальной очереди выполняются `Init`, затем `Start`. В каждой фазе сначала вызывается Shared, затем локальная сторона. После запуска экземпляры подключаются к Systems. Ошибка хука приводит к предупреждению и удалению компонента с его потребителями.
4. При удалении сначала уходят потребители. Для самого компонента выполняются `ComponentRemoving`, `Destroy` локальной стороны, `Shared.Destroy`, очистка scope и `ComponentRemoved`. Удаляй через Entity. Прямой вызов хука не обновит зависимости и индекс.

Все три хука необязательны. В `Init` подготовь локальные поля, в `Start` подпишись на события, в `Destroy` заверши работу с ещё доступными ресурсами. Избегай ожиданий внутри хуков. Для очистки используй `Scythe.add(self.Root.Scope, cleanup)`. Подписка на пакет возвращает функцию отписки. Для GoodSignal передай замыкание `function() connection:Disconnect() end`, поскольку проверка неизвестного поля у соединения может выбросить ошибку.

## Состояние

[State](src/shared/State.luau) предоставляет доступ к данным через вызываемые поля. `Props` — начальные параметры. Replica исключает Props из всех снимков. Вложенные таблицы из вызова поля заморожены.

| Вызов | Результат |
| --- | --- |
| `state.Current()` | Текущее значение |
| `state.Current(50)` | Замена значения |
| `state.Current(function(value: number) return value + 1 end)` | Изменение на основе предыдущего значения |
| `state.ManaData.Current()` | Вложенное поле с типизацией по сегментам |
| `state.ManaData.Current(50)` | Запись во вложенное поле |
| `const disconnect = state.Current.Changed(callback)` | Подписка, аргументы callback — новое и предыдущее значения |
| `state.ManaData.Current.Changed(callback)` | Подписка на вложенное поле |

Вызов без аргументов читает значение. Вызов с одним аргументом возвращает записанное значение. Для преобразования передай чистую функцию без ожиданий. В strict укажи тип аргумента преобразования явно. У Changed типы обоих аргументов выводятся автоматически. Число аргументов проверяется во время выполнения. Имя `Changed` зарезервировано для подписки внутри поля. Для динамического ключа используй `state[key]()`, где тип key соответствует полю. Массив или словарь заменяй целиком через его поле.

Для примеров с ManaData объяви эту ветку в CreateState. Строка `"ManaData.Current"` обозначает один буквальный ключ. Изменение дочернего поля создаёт новую таблицу родителя и уведомляет его подписчиков. Запись равного скалярного значения пропускается. Для досрочной отписки вызови `disconnect()`. Scope компонента очищает подписки автоматически.

В реплицируемом мире серверный вызов поля с аргументом сам записывает изменение в Replica. Клиентское зеркало получает начальный снимок вместо повторного вызова CreateState. Попытка записи на зеркале вызовет ошибку. У локального клиентского компонента своё состояние доступно для записи.

## Мир и Entity

См. [World](src/shared/World.luau), [Entity](src/shared/Entity.luau) и [индекс](src/shared/EntityComponentIndex.luau). Функции Sylith вызываются через точку, методы мира и сущности через двоеточие.

| Вызов | Поведение |
| --- | --- |
| `Sylith.CreateWorld(name)` | Локальный мир на текущей стороне |
| `Sylith.CreateWorld(name, { Replicate = true })` | Сервер публикует мир для всех |
| `Sylith.CreateWorld(name, { Replicate = true, Recipients = { player } })` | Получателем может быть Player или список. Пустой список никому не даёт доступ |
| `Sylith.ReplicateWorld(name, recipients)` | Начать репликацию существующего мира. Возвращает функцию остановки. Не вызывай повторно для уже опубликованного мира |
| `Sylith.GetWorld(name)` / `Sylith.GetLocalWorld(name)` | Первый предпочитает зеркало, второй смотрит только локальные миры. Оба могут вернуть nil |
| `world:CreateEntity()` / `world:GetEntity(entityId)` | Создать сущность / найти по ID внутри этого мира |
| `world:GetEntities()` | Копия словаря ID → Entity. ID могут иметь пропуски. В зеркале локальные ID отрицательные |
| `world:Query(Health, Movement)` | Итератор по снимку пересечения. Используй `for entityId, entity in world:Query(Health, Movement) do`. Несколько ключей одного вида дают одну Entity |
| `entity:GetComponent(definition, key)` / `entity:HasComponent(definition, key)` | Экземпляр или nil / boolean. Без ключа проверяется только Default |
| `entity:GetComponents(definition)` | Копия словаря ключ → экземпляр данного определения |
| `entity:RemoveComponent(definition, key)` | Возвращает boolean. При отсутствии экземпляра возвращает false |
| `world:DestroyEntity(entityId)` / `entity:Destroy()` | Удалить сущность вместе с компонентами |
| `world:Destroy()` | Закрыть мир и уничтожить его сущности. Проверка для обоих объектов — `:IsDestroyed()` |

**События.** Подписка через `:Connect(callback)`.

- `Sylith.WorldAdded` и `WorldRemoved` передают имя и мир. На клиенте мир может появиться позже стартового кода. Подпишись, проверь существующий мир через GetWorld и не подключай одну и ту же ссылку дважды.
- `world.EntityAdded`, `EntityRemoving`, `EntityRemoved` передают ID. В Removing ещё можно получить сущность. EntityAdded не гарантирует, что игровой код уже добавил все компоненты.
- `entity.ComponentAdded`, `ComponentRemoving`, `ComponentRemoved` передают ключ, экземпляр и имя в этом порядке. Подписываясь поздно, учитывай уже добавленные компоненты.
- У мира и Entity есть `Destroying` и `Destroyed` без аргументов.

### Instance и StreamingEnabled

Entity может существовать без физического объекта. Для персонажа на сервере установи `entity.Owner = player` и вызови `entity:BindToInstance(character, { DestroyWithInstance = true })`. Вторая настройка разрешена только серверу и уничтожает Entity при уничтожении объекта. Без неё связь можно снять через `entity:UnbindInstance()`.

[InstanceBinding](src/shared/InstanceBinding.luau) и [InstanceReference](src/shared/InstanceReference.luau) используют CollectionService и ID. `entity:GetInstanceId()` может сохраняться, пока `entity:GetInstance()` возвращает nil. На клиенте обработай обе очередности появления модели и Entity. Подпишись на `InstanceAdded(instance)` и `InstanceRemoved(instance)`, затем проверь текущую ссылку. При выгрузке освободи эффекты и ввод, при возврате подключи их заново. `BindingChanged` сообщает об изменении привязки без аргументов.

Для попадания по детали вызови `world:GetEntityByInstance(part, true)`, чтобы проверить также предков. Без второго аргумента поиск точный. Возможен nil. Одна модель может быть привязана только к одной Entity в пределах мира.

## Системы

[Systems](src/shared/Systems.luau) доступен через `Sylith.Systems`. Зарегистрируй обработчик один раз на стороне. Он получает каждый запущенный экземпляр конкретного определения во всех мирах этой стороны, включая разные ключи. Для ограничения одним миром проверь `component.World`. Не запускай отдельный цикл из каждого Start.

```lua
const Systems = require(ReplicatedStorage.Packages.Sylith).Systems
const stop = Systems.For(Stamina).Each(function(component, deltaTime)
	if rawequal(component.World, world) then
		const state = component.State
		state.Current(math.min(state.Maximum(), state.Current() + 5 * deltaTime))
	end
end, 0.2)
world.Destroying:Connect(stop)
```

Этот фрагмент продолжает серверный пример. Интервал в секундах, без него обновление идёт на Heartbeat. Используй фактический deltaTime. Избегай yield внутри обработчика. Вызов `stop()` снимает регистрацию.

## Сеть

Два условия публикации компонента — мир реплицируется и в шаблоне стоит `Replicated = true`. Для синхронизации состояния достаточно этих условий и регистрации определений. Поле `Network` нужно для сообщений. Удалённую Entity и её компоненты восстанавливает [ReplicationClient](src/client/ReplicationClient.luau). Вручную дублировать их на клиенте не нужно.

[ReplicationServer](src/server/ReplicationServer.luau) передаёт имя, ключ, снимок State и ссылки на зависимости по номерам слотов. [Replication.Copy](src/shared/Replication.luau) допускает строки, числа, boolean, Vector2, Vector3, Color3, CFrame и простые ациклические таблицы без метатаблиц. Для каждого уровня выбери словарь со строковыми ключами или плотный массив с индекса 1. Не передавай Instance, функции, scope и сами компоненты. Не клади секретные серверные данные в реплицируемые поля.

### Контракт пакетов

В общем модуле создай контракт один раз. В шаблоне укажи `Network = contract` и `Replicated = true`. Используй `:WithServer` и `:WithClient` на соответствующих сторонах. Каждая сторона должна создать структуры ByteNet в одинаковом порядке внутри фабрики.

```lua
--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Network = require(ReplicatedStorage.Packages.Sylith).Network
const ByteNet = require(ReplicatedStorage.Packages.ByteNetMax)

return Network.Define("AbilityDemo", function()
	const slot = ByteNet.struct({ Slot = ByteNet.uint8 })
	return {
		RequestAbility = Network.Request(slot, 0.1, function(data: typeof(slot))
			return data.Slot >= 1 and data.Slot <= 4
		end),
		AbilityStarted = Network.Event(slot),
	}
end)
```

В типе Root укажи `read Network: typeof(contract.Server(0))` или `read Network: typeof(contract.Client(0))`. Внутри typeof вызов не выполняется. Дальше `packets` означает `self.Root.Network.Packets`.

| Сторона | Отправка | Подписка в Start |
| --- | --- | --- |
| Клиент | `packets.RequestAbility.Send({ Slot = 1 })` | `packets.AbilityStarted.Listen(function(data) ... end)` |
| Сервер | `packets.AbilityStarted.Send(data, player)` | `packets.RequestAbility.Listen(function(data, player) ... end)` |

- [NetworkRouter](src/shared/NetworkRouter.luau) направляет пакет в конкретный экземпляр по адресу Replica и слоту. Подписку можно снять функцией, возвращённой Listen. При очистке scope закрывается весь канал экземпляра.
- Для запроса от игрока назначь владельца на сервере. Роутер проверяет видимость, владельца, последовательность, интервал и валидатор. Валидатор должен быть быстрым, без ожидания. В обработчике дополнительно проверь игровое право на действие, ресурсы и кулдаун.
- `Send` возвращает результат локальной отправки. Подтверждение действия приходит отдельным событием. Серверный Send без второго аргумента отправляет событие доступным получателям. Пакеты до подключения канала могут потеряться. Длительные изменения храни в State.
- Для сервиса без Entity открой `contract.Server(scope)` или `contract.Client(scope)` один раз на стороне. У такого канала нет владельца Entity. Проверяй права самостоятельно и закрывай scope через Scythe.

## Проверка изменений

| Симптом | Что проверить первым |
| --- | --- |
| Модуль не найден | Фактический маршрут Rojo, регистр имени, доступность на этой стороне |
| AddComponent не выводит тип | Импортирован готовый модуль с конкретным типом, без стирания через реестр, unknown или any |
| Клиент не видит компонент | Аудитория мира, флаг Replicated, одинаковое Name, загрузка входного модуля до появления зеркала |
| Missing или Ambiguous dependency | Правильное определение, та же Entity, порядок добавления, явный выбор экземпляра для слота |
| Запрос не приходит | Назначение Owner, наличие канала, правила доступа, интервал и валидатор |
| После респавна два обработчика | Очистка Scope, повторная подписка при InstanceAdded и отключение при InstanceRemoved |

Проверь два экземпляра с разными ключами, повторное удаление, независимость State, каскад зависимостей и освобождение подписок. Для сетевого кода проверь начальный снимок, последующую запись и удаление на клиенте. Для приватного мира проверь также клиента вне списка получателей.
