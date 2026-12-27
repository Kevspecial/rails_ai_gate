class CreateShop < ActiveRecord::Migration[8.0]
  def change
    create_table :accounts do |t|
      t.string :name
    end
    create_table :users do |t|
      t.references :account
      t.string :role
    end
    create_table :orders do |t|
      t.references :account
    end
    create_table :refunds do |t|
      t.references :order
      t.integer :amount_cents
      t.string :idempotency_key, null: false, index: { unique: true }
      t.integer :process_id
      t.timestamps
    end
  end
end
